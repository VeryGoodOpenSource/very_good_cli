import 'dart:async';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:glob/glob.dart';
import 'package:mason/mason.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:process/process.dart' show LocalProcessManager, ProcessManager;
import 'package:pubspec_parse/pubspec_parse.dart';
import 'package:universal_io/io.dart';
import 'package:very_good_cli/src/coverage/coverage.dart';
import 'package:very_good_cli/src/pubspec_workspace/pubspec_workspace.dart';
import 'package:very_good_cli/src/test_optimizer/test_optimizer.dart';
import 'package:very_good_test_runner/very_good_test_runner.dart';

export 'package:very_good_cli/src/coverage/coverage.dart';
export 'package:very_good_cli/src/test_optimizer/test_optimizer.dart';

part 'dart_cli.dart';
part 'flutter_cli.dart';
part 'git_cli.dart';
part 'test_cli_runner.dart';
part 'test_event_reporter.dart';
part 'test_reporter.dart';
part 'test_run_recorder.dart';

const R Function<R>(
  R Function(), {
  Function? onError,
  ZoneSpecification? zoneSpecification,
  Map<Object?, Object?>? zoneValues,
})
_asyncRunZoned = runZoned;

/// Type definition for [Process.run].
typedef RunProcess = Future<ProcessResult> Function(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  bool runInShell,
});

/// This class facilitates overriding [Process.run].
/// It should be extended by another class in client code with overrides
/// that construct a custom implementation.
@visibleForTesting
abstract class ProcessOverrides {
  static final _token = Object();

  /// Returns the current [ProcessOverrides] instance.
  ///
  /// This will return `null` if the current [Zone] does not contain
  /// any [ProcessOverrides].
  ///
  /// See also:
  /// * [ProcessOverrides.runZoned] to provide [ProcessOverrides]
  /// in a fresh [Zone].
  ///
  static ProcessOverrides? get current {
    return Zone.current[_token] as ProcessOverrides?;
  }

  /// Runs [body] in a fresh [Zone] using the provided overrides.
  static R runZoned<R>(R Function() body, {RunProcess? runProcess}) {
    final overrides = _ProcessOverridesScope(runProcess);
    return _asyncRunZoned(body, zoneValues: {_token: overrides});
  }

  /// The method used to run a [Process].
  RunProcess get runProcess => Process.run;
}

class _ProcessOverridesScope(final RunProcess? _runProcess)
    extends ProcessOverrides {
  final ProcessOverrides? _previous = ProcessOverrides.current;
  @override
  RunProcess get runProcess {
    return _runProcess ?? _previous?.runProcess ?? super.runProcess;
  }
}

/// Abstraction for running commands via command-line.
class _Cmd {
  /// Runs the specified [cmd] with the provided [args].
  ///
  /// If [timeout] is provided, the process will be terminated after the
  /// specified duration with a [ProcessException].
  static Future<ProcessResult> run(
    String cmd,
    List<String> args, {
    required Logger logger,
    bool throwOnError = true,
    String? workingDirectory,
    Duration? timeout,
  }) async {
    logger.detail('Running: $cmd with $args');
    final runProcess = ProcessOverrides.current?.runProcess ?? Process.run;
    final processFuture = runProcess(
      cmd,
      args,
      runInShell: true,
      workingDirectory: workingDirectory,
    );
    final ProcessResult result;
    if (timeout != null) {
      try {
        result = await processFuture.timeout(timeout);
      } on TimeoutException {
        throw ProcessException(
          cmd,
          args,
          'Timed out after ${timeout.inSeconds} seconds. '
          'Check your internet connection.',
          -1,
        );
      }
    } else {
      result = await processFuture;
    }
    logger
      ..detail('stdout:\n${result.stdout}')
      ..detail('stderr:\n${result.stderr}');

    if (throwOnError) {
      _throwIfProcessFailed(result, cmd, args);
    }
    return result;
  }

  static Iterable<Future<T>> runWhere<T>({
    required Future<T> Function(FileSystemEntity) run,
    required bool Function(FileSystemEntity) where,
    String cwd = '.',
  }) {
    return sortedPubspecs(where: where, cwd: cwd).map(run);
  }

  /// Returns the pubspec entries under [cwd] that match [where], sorted
  /// deterministically across platforms.
  ///
  /// Factored out of [runWhere] so callers that need to iterate the matches
  /// sequentially (and short-circuit between iterations) can do so without
  /// eagerly starting the next future on each `moveNext` the way `.map` does.
  static List<FileSystemEntity> sortedPubspecs({
    required bool Function(FileSystemEntity) where,
    String cwd = '.',
  }) {
    return Directory(cwd).listSync(recursive: true).where(where).toList()
      ..sort((a, b) {
        /// Linux and macOS have different sorting behaviors
        /// regarding the order that the list of folders/files are returned.
        /// To ensure consistency across platforms, we apply a
        /// uniform sorting logic.
        final aSplit = p.split(a.path);
        final bSplit = p.split(b.path);
        final aLevel = aSplit.length;
        final bLevel = bSplit.length;

        if (aLevel == bLevel) {
          return aSplit.last.compareTo(bSplit.last);
        } else {
          return aLevel.compareTo(bLevel);
        }
      });
  }

  static void _throwIfProcessFailed(
    ProcessResult pr,
    String process,
    List<String> args,
  ) {
    if (pr.exitCode != 0) {
      final values = {
        'Standard out': pr.stdout.toString().trim(),
        'Standard error': pr.stderr.toString().trim(),
      }..removeWhere((k, v) => v.isEmpty);

      var message = 'Unknown error';
      if (values.isNotEmpty) {
        message = values.entries.map((e) => '${e.key}\n${e.value}').join('\n');
      }

      throw ProcessException(process, args, message, pr.exitCode);
    }
  }
}

const _ignoredDirectories = {
  'ios',
  'android',
  'windows',
  'linux',
  'macos',
  '.symlinks',
  '.plugin_symlinks',
  '.dart_tool',
  'build',
  '.fvm',
};

bool _isPubspec(FileSystemEntity entity) {
  if (entity is! File) return false;
  return p.basename(entity.path) == 'pubspec.yaml';
}

extension on Set<String> {
  bool excludes(FileSystemEntity entity) =>
      p.split(entity.path).any(_ignoredDirectories.contains) ||
      ignores(entity.path);

  /// Whether a segment of [path] is one of these values, or [path] matches
  /// one of them as a glob.
  bool ignores(String path) {
    final segments = p.split(path);
    return any(
      (value) =>
          value.isNotEmpty &&
          (segments.contains(value) || Glob(value).matches(path)),
    );
  }
}
