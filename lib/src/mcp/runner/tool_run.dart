import 'dart:async';
import 'dart:convert';
import 'dart:io' show IOOverrides, IOSink, Stdout, StdoutException, stderr;

import 'package:args/command_runner.dart';
import 'package:dart_mcp/server.dart';
import 'package:mason/mason.dart' hide packageVersion;
import 'package:meta/meta.dart';
import 'package:very_good_cli/src/cli/cli.dart';
import 'package:very_good_cli/src/commands/packages/commands/check/commands/commands.dart';
import 'package:very_good_cli/src/mcp/runner/models/models.dart';

/// {@template tool_run}
/// A single in-process tool invocation run by the MCP server.
///
/// Owns the buffer that captures the command's output and turns the outcome
/// of the run into a [CallToolResult].
/// {@endtemplate}
class ToolRun({
  /// The name of the MCP tool being run.
  required final String toolName,

  /// The equivalent `very_good` command line, used for diagnostics.
  required final String commandString,

  /// The working directory the command runs in, if any.
  required final String? directory,

  /// The raw arguments of the MCP tool request, if any.
  required final Map<String, Object?>? requestArguments,
}) {
  /// {@macro tool_run}
  this;

  final StringBuffer _output = StringBuffer();

  final TestRunRecorder _recorder = TestRunRecorder();

  final LicenseCheckRecorder _licenseRecorder = LicenseCheckRecorder();

  String get _capturedOutput =>
      sanitizeCommandOutput(_output.toString()).trim();

  /// Runs [command] with `stdout`/`stderr` redirected into this run's buffer
  /// and returns its exit code.
  ///
  /// What a test run or a license check reports beyond its exit code is
  /// recorded through this run's [TestRunRecorder] and [LicenseCheckRecorder].
  ///
  /// The [Logger] is built inside the zone because mason captures
  /// `IOOverrides.current` at construction time.
  Future<int> capture(Future<int> Function(Logger logger) command) {
    final sink = CapturingStdout(_output);
    return LicenseCheckRecorder.runZoned(
      () => TestRunRecorder.runZoned(
        () => IOOverrides.runZoned(
          () => command(Logger()),
          stdout: () => sink,
          stderr: () => sink,
        ),
        recorder: _recorder,
      ),
      recorder: _licenseRecorder,
    );
  }

  /// Maps the command's [exitCode] to a success or failure result.
  ///
  /// The failure reason follows the exit code: [ExitCode.usage] is flagged as
  /// a usage error, and every other code is refined through
  /// [_recordedReason].
  CallToolResult resultFor(int exitCode) {
    if (exitCode == ExitCode.success.code) return _success();

    return _failure(
      'failed with exit code $exitCode.',
      failureType: _recordedFailureType(exitCode),
      isUsageError: exitCode == ExitCode.usage.code,
    );
  }

  /// Classifies [exitCode] with [ToolFailureType.fromExitCode], unless the
  /// license check recorded banned dependencies.
  ///
  /// A banned license exits with [ExitCode.config], like an invalid
  /// configuration does, but the arguments were valid and the check did its
  /// job: it is a [ToolFailureType.business] failure, not a validation one.
  ToolFailureType _recordedFailureType(int exitCode) =>
      _licenseRecorder.bannedDependencies != null
      ? ToolFailureType.business
      : ToolFailureType.fromExitCode(exitCode);

  /// Maps an [error] thrown by the command to a failure result.
  ///
  /// Accepts any thrown object, not only an [Exception], so that an [Error]
  /// escaping a command (such as the [StateError] mason throws when it prompts
  /// without a terminal attached) is reported with the same structured
  /// payload as every other failure instead of leaking a raw stack trace to
  /// the client.
  ///
  /// The failure is classified by [ToolFailureType.fromError]. Any error
  /// other than a [UsageException] also logs its [stackTrace].
  CallToolResult resultForError(Object error, StackTrace stackTrace) {
    final failureType = ToolFailureType.fromError(error);
    return switch (error) {
      UsageException(:final message) => _failure(
        'usage error: $message',
        failureType: failureType,
        isUsageError: true,
      ),
      _ => _failure(
        'threw an error: $error',
        failureType: failureType,
        stackTrace: stackTrace,
      ),
    };
  }

  /// Builds a timeout failure result for a run that exceeded its wall-clock
  /// budget.
  ///
  /// Used by the MCP server to bound a tool call's wall-clock duration: when
  /// the budget is exceeded the server signals the run to tear down its
  /// subprocess, awaits the unwind, and then returns this result so the
  /// server lock is released and queued calls can proceed.
  CallToolResult resultForTimeout(Duration timeout) => _failure(
    'timed out after ${timeout.inSeconds} seconds.',
    failureType: ToolFailureType.timeout,
  );

  /// Refines [failureType]'s default [ToolFailureType.failureReason] with
  /// what the test run or the license check recorded.
  ///
  /// For a [ToolFailureType.business] failure, banned dependencies name a
  /// banned license, and failing tests take precedence over an unmet coverage
  /// threshold, since they are the actionable cause. Any other type uses its
  /// default reason.
  ToolFailureReason _recordedReason(ToolFailureType failureType) {
    if (failureType == ToolFailureType.business) {
      if (_licenseRecorder.bannedDependencies != null) {
        return ToolFailureReason.licenseBanned;
      }
      if (_recorder.testsFailed) return ToolFailureReason.testFailure;
      if (_recorder.coverageNotMet != null) {
        return ToolFailureReason.coverageBelowThreshold;
      }
    }
    return failureType.failureReason;
  }

  CallToolResult _success() => StructuredToolSuccess(
    toolName: toolName,
    commandString: commandString,
    directory: directory,
    capturedOutput: _capturedOutput,
    attemptedArguments: requestArguments,
    testResults: _recorder.results,
  ).toCallToolResult();

  /// Builds a structured JSON failure result from [reason] and [failureType].
  ///
  /// The failure reason is picked from [isUsageError] (which upgrades a
  /// [ToolFailureType.validation] failure to [ToolFailureReason.usageError])
  /// and otherwise refined with [_recordedReason] from the test run and
  /// license check side channels, so every caller passes the context they
  /// have and the single decision lives here.
  ///
  /// The captured command output is surfaced as `partialResults` so any
  /// diagnostics emitted before a failure or throw are preserved. A short
  /// human-readable summary is also logged to the real stderr (the stdio
  /// transport forbids non-JSON on stdout, so stderr is free for diagnostics).
  CallToolResult _failure(
    String reason, {
    required ToolFailureType failureType,
    bool isUsageError = false,
    StackTrace? stackTrace,
  }) {
    final captured = _capturedOutput;
    stderr.writeln(
      '[very_good_mcp] "$toolName" ${failureType.name} error: $reason '
      '(command: $commandString)',
    );
    if (stackTrace != null) {
      stderr.writeln('[very_good_mcp] Stack trace: $stackTrace');
    }
    final failureReason = isUsageError
        ? ToolFailureReason.usageError
        : _recordedReason(failureType);
    return StructuredToolError(
      toolName: toolName,
      reason: reason,
      failureType: failureType,
      failureReason: failureReason,
      commandString: commandString,
      directory: directory,
      attemptedArguments: requestArguments,
      capturedOutput: captured,
      testResults: _recorder.results,
      coverage: failureReason == ToolFailureReason.coverageBelowThreshold
          ? _recorder.coverageNotMet
          : null,
      bannedDependencies: failureReason == ToolFailureReason.licenseBanned
          ? _licenseRecorder.bannedDependencies
          : null,
    ).toCallToolResult();
  }
}

/// A [Stdout] that captures everything written to it into a [StringBuffer]
/// instead of the real process stdout/stderr.
///
/// Used to redirect a command's in-process [Logger] output (which mason routes
/// through `stdout`/`stderr`, including progress spinners) away from the real
/// stdout shared with the MCP JSON-RPC stream. It reports no terminal so mason
/// emits plain, animation-free lines.
@visibleForTesting
class CapturingStdout(final StringBuffer _buffer) implements Stdout {
  /// Creates a [CapturingStdout] that appends all writes to [_buffer].
  this;

  @override
  Encoding encoding = utf8;

  @override
  String lineTerminator = '\n';

  @override
  void write(Object? object) => _buffer.write(object ?? 'null');

  @override
  void writeln([Object? object = '']) => _buffer.writeln(object ?? '');

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) =>
      _buffer.writeAll(objects, separator);

  @override
  void writeCharCode(int charCode) => _buffer.writeCharCode(charCode);

  @override
  void add(List<int> data) {
    try {
      _buffer.write(encoding.decode(data));
    } on FormatException {
      _buffer.write(String.fromCharCodes(data));
    }
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.forEach(add);

  @override
  Future<void> flush() async {}

  @override
  Future<void> close() async {}

  @override
  Future<void> get done => Future<void>.value();

  @override
  bool get hasTerminal => false;

  @override
  bool get supportsAnsiEscapes => false;

  @override
  int get terminalColumns {
    throw const StdoutException('No terminal attached');
  }

  @override
  int get terminalLines {
    throw const StdoutException('No terminal attached');
  }

  @override
  IOSink get nonBlocking => this;
}

/// Matches a CSI ANSI escape sequence (colors, cursor moves, line erases).
final _ansiEscape = RegExp(r'\x1B\[[0-?]*[ -/]*[@-~]');

/// Renders raw captured command output as plain text for a tool result.
///
/// In-process commands (and the test subprocesses they reformat) animate
/// progress with ANSI escape sequences and carriage returns: a spinner redraws
/// a single line in place with `\r` and erases it with `\x1B[2K`. A terminal
/// resolves those to clean lines, but the raw bytes surfaced to an MCP client
/// collapse into one run-on line. This reproduces the terminal's settled view:
///
/// * strips ANSI escape sequences;
/// * normalizes `\r\n` to `\n`; and
/// * collapses carriage-return redraws to the text after the last `\r` on each
///   line (the final state the user would see), trimming trailing padding.
@visibleForTesting
String sanitizeCommandOutput(String raw) {
  return raw
      .replaceAll(_ansiEscape, '')
      .replaceAll('\r\n', '\n')
      .split('\n')
      .map((line) {
        final output = line.contains('\r') ? line.split('\r').last : line;
        return output.trimRight();
      })
      .join('\n');
}
