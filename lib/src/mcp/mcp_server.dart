import 'dart:async';
import 'dart:io' show Directory, IOOverrides, ProcessSignal;

import 'package:dart_mcp/server.dart';
import 'package:mason/mason.dart' hide packageVersion;
import 'package:meta/meta.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:very_good_cli/src/cli/cli.dart';
import 'package:very_good_cli/src/command_runner.dart';
import 'package:very_good_cli/src/mcp/lock.dart';
import 'package:very_good_cli/src/mcp/structured_tool_error.dart';
import 'package:very_good_cli/src/mcp/tool_run.dart';
import 'package:very_good_cli/src/version.dart';

/// {@template command_runner_builder}
/// Builds a [VeryGoodCommandRunner] bound to the provided [logger].
///
/// A builder (rather than a prebuilt runner) is required so the runner — and
/// therefore its mason [Logger] — can be constructed *inside* the
/// [IOOverrides] zone that redirects `stdout`/`stderr`. mason captures
/// `IOOverrides.current` once, at [Logger] construction, so a runner built
/// outside the zone would still write to the real process stdout and corrupt
/// the MCP JSON-RPC stream.
/// {@endtemplate}
typedef CommandRunnerBuilder = VeryGoodCommandRunner Function({
  required Logger logger,
});

/// The default [CommandRunnerBuilder] used when none is injected.
@visibleForTesting
VeryGoodCommandRunner defaultCommandRunnerBuilder({required Logger logger}) =>
    VeryGoodCommandRunner(logger: logger);

/// {@template very_good_mcp_server}
/// MCP Server for Very Good CLI.
///
/// This server exposes Very Good CLI functionality through the
/// Model Context Protocol, allowing AI assistants to interact
/// with the CLI programmatically.
/// {@endtemplate}
final class VeryGoodMCPServer({
  required StreamChannel<String> channel,

  /// {@macro command_runner_builder}
  final CommandRunnerBuilder _commandRunnerBuilder =
      defaultCommandRunnerBuilder,
}) extends MCPServer with ToolsSupport {
  /// {@macro very_good_mcp_server}
  this
    : super.fromStreamChannel(
        channel,
        implementation: Implementation(
          name: 'very_good_cli',
          version: packageVersion,
        ),
        instructions:
            'A Very Good CLI MCP server that provides tools '
            'for creating and managing Dart/Flutter projects.',
      );

  /// Serializes tool runs.
  ///
  /// [_runToolCommand] switches the process-global `Directory.current`, so tool
  /// runs must not overlap — the MCP transport can dispatch tool calls
  /// concurrently (pipelined requests), and overlapping runs would corrupt each
  /// other's working directory. The [Lock] keeps at most one run in flight.
  final _lock = Lock();

  @override
  FutureOr<InitializeResult> initialize(InitializeRequest request) async {
    final result = await super.initialize(request);

    _registerTools();

    return result;
  }

  void _registerTools() {
    // Create project tool
    registerTool(
      Tool(
        name: 'create',
        description: '''
Create a very good Dart or Flutter project in seconds based on the provided template. Each template has a corresponding sub-command.
        ''',
        inputSchema: ObjectSchema(
          properties: {
            'subcommand': UntitledSingleSelectEnumSchema(
              description: '''
The available subcommands to provide an specific template, are:
app_ui_package - Generate a Very Good App UI package.
dart_cli - Generate a Very Good Dart CLI application.
dart_package - Generate a Very Good Dart package.
docs_site - Generate a Very Good documentation site.
flame_game - Generate a Very Good Flame game.
flutter_app - Generate a Very Good Flutter application.
flutter_package - Generate a Very Good Flutter package.
flutter_plugin - Generate a Very Good Flutter plugin.
''',
              values: [
                'app_ui_package',
                'flame_game',
                'flutter_app',
                'flutter_package',
                'flutter_plugin',
                'dart_cli',
                'dart_package',
                'docs_site',
              ],
            ),
            'name': StringSchema(description: 'Project name'),
            'description': StringSchema(
              description: '''
The description for this new project.
(defaults to "A Very Good Project created by Very Good CLI.")''',
            ),
            'org_name': StringSchema(
              description: '''
The organization for this new project.
(defaults to "com.example.verygoodcore")''',
            ),
            'output_directory': StringSchema(
              description: '''The desired output directory when creating a new project.''',
            ),
            'application_id': StringSchema(
              description: '''The bundle identifier on iOS or application id on Android. (defaults to <org-name>.<project-name>)''',
            ),
            'platforms': StringSchema(
              description: '''
Comma-separated platforms. 'Example: "android,ios,web".
The values for platforms are: android, ios, web, macos, linux, and windows.
If is omitted, then all platforms are enabled by default.
Only available for subcommands: flutter_plugin with all values) and flame_game (only android and ios)
                  ''',
            ),
            'publishable': BooleanSchema(
              description: '''
Whether package is intended for publishing (flutter_package, dart_package  only)''',
            ),
            'workspace': BooleanSchema(
              description: '''
Whether the generated project should resolve its dependencies from a parent Pub workspace.''',
            ),
            'executable-name': StringSchema(
              description: '''
CLI custom executable name (dart_cli  only)''',
            ),
            'template': StringSchema(
              description: '''
The template used to generate this new project.
The values are:
core - Generate a Very Good Flutter application.
If is omitted, then core will be selected.
''',
            ),
          },
          required: ['subcommand', 'name'],
        ),
      ),
      _handleCreate,
    );

    // Test tool
    registerTool(
      Tool(
        name: 'test',
        description: 'Run tests in a Dart or Flutter project.',
        inputSchema: ObjectSchema(
          properties: {
            'directory': StringSchema(
              description:
                  'The package to test (defaults to current directory). '
                  'Can be absolute or relative path to project root. '
                  'A package path belongs here, not in "paths".',
            ),
            'paths': ListSchema(
              description:
                  'Test files or directories to run, relative to the package '
                  'selected by "directory" (e.g. '
                  "['test/src/foo_test.dart', 'test/widgets']). These are "
                  'targets inside that one package: to test a different '
                  'package, set "directory" to it rather than putting its '
                  'path here. When omitted, the whole suite runs. Cannot be '
                  'combined with "recursive". Note that targeting specific '
                  'paths disables the test optimization step.',
              items: StringSchema(),
            ),
            'dart': BooleanSchema(
              description: '''Whether to run Dart tests. If not specified, Flutter tests will be run if a Flutter project is detected.''',
            ),
            'coverage': BooleanSchema(
              description: 'Whether to collect coverage information.',
            ),
            'recursive': BooleanSchema(
              description:
                  'Run tests recursively for all nested packages. '
                  'Cannot be combined with "paths", because each package runs '
                  'in its own working directory and a path is only meaningful '
                  'within one of them.',
            ),
            'ignore': StringSchema(
              description:
                  'Comma-separated packages to leave out of a recursive run, '
                  'as directory names or globs of the package path relative '
                  'to "directory". Example: "example,packages/legacy_*". '
                  'Packages inside an ignored directory are left out too. '
                  'Requires "recursive".',
            ),
            'optimization': BooleanSchema(
              description: '''
Whether to apply optimizations for test performance.
Automatically disabled when --platform is specified.
Add the `skip_very_good_optimization` tag to specific test files to disable them individually.
(defaults to on)''',
            ),
            'concurrency': StringSchema(
              description: '''
The number of concurrent test suites run.
Automatically set to 1 when --platform is specified.
(defaults to "4")''',
            ),
            'tags': StringSchema(
              description:
                  '''Run only tests associated with the specified tags.''',
            ),
            'exclude_coverage': StringSchema(description: excludeCoverageHelp),
            'exclude_tags': StringSchema(
              description:
                  'Run only tests that do not have the specified tags.',
            ),
            'min_coverage': StringSchema(
              description:
                  '''Whether to enforce a minimum coverage percentage.''',
            ),
            'test_randomize_ordering_seed': StringSchema(
              description: '''The seed to randomize the execution order of test cases within test files.''',
            ),
            'update_goldens': BooleanSchema(
              description: '''
Whether "matchesGoldenFile()" calls within your test methods should update the golden files.''',
            ),
            'force_ansi': BooleanSchema(
              description: '''
Whether to force ansi output. If not specified, it will maintain the default behavior based on stdout and stderr.''',
            ),
            'dart-define': StringSchema(
              description: '''
Additional key-value pairs that will be available as constants from the String.fromEnvironment, bool.fromEnvironment, int.fromEnvironment, and double.fromEnvironment constructors.
Multiple defines can be passed by repeating "--dart-define" multiple times.
(e.g., foo=bar)
''',
            ),
            'dart-define-from-file': StringSchema(
              description: '''
The path of a .json or .env file containing key-value pairs that will be available as environment variables. These can be accessed using the String.fromEnvironment, bool.fromEnvironment, and int.fromEnvironment constructors.
Multiple defines can be passed by repeating "--dart-define-from-file" multiple times. Entries from "--dart-define" with identical keys take precedence over entries from these files.''',
            ),
            'platform': StringSchema(
              description: '''
The platform to run tests on.
The available values are: chrome, vm, android, ios.
Only one value can be selected.
  ''',
            ),
            'run_skipped': BooleanSchema(
              description:
                  'Run skipped tests instead of skipping them. '
                  'Only applies to Dart tests (dart: true).',
            ),
            'check_ignore': BooleanSchema(
              description:
                  'Whether to check for and respect coverage ignore comments '
                  '(e.g. // coverage:ignore-line). '
                  'Only applies to Dart tests (dart: true).',
            ),
            'show_uncovered': BooleanSchema(
              description:
                  'Whether to list uncovered lines when coverage is below '
                  '100%. Implicitly enables coverage collection when used '
                  'alone. Useful for identifying which lines still need '
                  'tests after a min_coverage failure.',
            ),
            'timeout_seconds': IntegerSchema(
              description:
                  'Wall-clock budget for the whole test run, in seconds. '
                  'When exceeded, the MCP server signals the test runner to '
                  'tear down its flutter_tester subprocess, awaits the '
                  'unwind, and returns a "timeout" failure so the server '
                  'lock is released and queued calls can proceed. Use this '
                  'to bound tests that can hang indefinitely, such as a '
                  'tester.pumpAndSettle() call without a timeout argument '
                  'or a tester.runAsync() that awaits a future that never '
                  'completes — the underlying test runner cannot catch '
                  'these hangs on its own. When omitted, no timeout is '
                  'applied.',
            ),
          },
        ),
      ),
      _handleTest,
    );

    // Packages get tool
    registerTool(
      Tool(
        name: 'packages_get',
        description: '''
            Install or update a Dart/Flutter package dependencies.
            Use after creating a project or modifying pubspec.yaml.
            Supports recursive installation and package exclusion.''',
        inputSchema: ObjectSchema(
          properties: {
            'directory': StringSchema(
              description:
                  'Target directory path (defaults to current directory). '
                  'Can be absolute or relative path to project root.',
            ),
            'recursive': BooleanSchema(
              description:
                  'Install dependencies for all nested packages recursively. '
                  'Useful for monorepos or projects with multiple packages.',
            ),
            'ignore': StringSchema(
              description:
                  'Comma-separated list of package names to skip. '
                  'Example: "package1,package2". '
                  'Useful to avoid processing problematic packages.',
            ),
          },
        ),
      ),
      _handlePackagesGet,
    );

    // Packages check licenses tool
    registerTool(
      Tool(
        name: 'packages_check_licenses',
        description: '''
            Verify package licenses for compliance and validation in a Dart or Flutter project.
            Identifies license types (MIT, BSD, Apache, etc.) for all
            dependencies. Use to ensure license compatibility.''',
        inputSchema: ObjectSchema(
          properties: {
            'directory': StringSchema(
              description:
                  'Target directory path (defaults to current directory). '
                  'Path to the project root containing pubspec.yaml.',
            ),
            'licenses': BooleanSchema(
              description:
                  'Verify all package licenses (defaults to true). '
                  'Currently the only supported check type. '
                  'Reports license types for all dependencies.',
            ),
          },
        ),
      ),
      _handlePackagesCheck,
    );
  }

  /// The `create` subcommands that define the `--workspace` flag.
  ///
  /// `docs_site` is intentionally excluded because it does not mix in the
  /// `Workspace` mixin and therefore rejects the flag.
  static const _workspaceSubcommands = {
    'app_ui_package',
    'flame_game',
    'flutter_app',
    'flutter_package',
    'flutter_plugin',
    'dart_cli',
    'dart_package',
  };

  List<String> _parseCreate(Map<String, Object?> args) {
    final subcommand = args['subcommand']! as String;
    final name = args['name']! as String;

    return [
      'create',
      subcommand,
      name,
      ..._option(args, 'description', '--desc'),
      ..._option(args, 'org_name', '--org-name'),
      ..._option(args, 'output_directory', '-o'),
      ..._option(args, 'application_id', '--application-id'),
      ..._option(args, 'platforms', '--platforms'),
      ..._flag(args, 'publishable', '--publishable'),
      if (_workspaceSubcommands.contains(subcommand))
        ...switch (args['workspace']) {
          true => ['--workspace'],
          false => ['--no-workspace'],
          _ => const <String>[],
        },
      ..._option(args, 'executable-name', '--executable-name'),
      ..._option(args, 'template', '-t'),
    ];
  }

  List<String> _parseTest(Map<String, Object?> args) {
    final paths = args['paths'] as List<Object?>? ?? const [];

    // NOTE: 'directory' is intentionally not added here. It is applied as the
    // working directory in [_runToolCommand], not as a positional test target.
    // 'timeout_seconds' is also intentionally not forwarded as a flag: it is
    // enforced as a wall-clock budget in [_runToolCommand]. The `dart test`
    // subcommand would reject a `--timeout` flag, and `flutter test`'s own
    // per-test timeout does not fire when a test awaits a future that never
    // completes, which is the hang [timeout_seconds] exists to bound.
    return [
      ..._flag(args, 'dart', 'dart'),
      'test',
      ..._flag(args, 'coverage', '--coverage'),
      ..._flag(args, 'recursive', '-r'),
      for (final package
          in (args['ignore'] as String?)?.split(',') ?? const <String>[]) ...[
        '--ignore',
        package.trim(),
      ],
      if (args['optimization'] == false) '--no-optimization',
      ..._option(args, 'concurrency', '-j'),
      ..._option(args, 'tags', '-t'),
      ..._option(args, 'exclude_coverage', '--exclude-coverage'),
      ..._option(args, 'exclude_tags', '-x'),
      ..._option(args, 'min_coverage', '--min-coverage'),
      ..._option(
        args,
        'test_randomize_ordering_seed',
        '--test-randomize-ordering-seed',
      ),
      ..._flag(args, 'update_goldens', '--update-goldens'),
      ..._flag(args, 'force_ansi', '--force-ansi'),
      ..._option(args, 'dart-define', '--dart-define'),
      ..._option(args, 'dart-define-from-file', '--dart-define-from-file'),
      ..._option(args, 'platform', '--platform'),
      ..._flag(args, 'run_skipped', '--run-skipped'),
      ..._flag(args, 'check_ignore', '--check-ignore'),
      ..._flag(args, 'show_uncovered', '--show-uncovered'),
      // Positional test targets go last, after every option, so that they are
      // parsed as `rest` rather than as a value for the preceding option. The
      // `--` terminator keeps a target that begins with `-` from being read as
      // an option; the parser strips it back out of `rest`, so the test command
      // sees the paths and nothing else.
      if (paths.isNotEmpty) ...['--', ...paths.cast<String>()],
    ];
  }

  /// Returns `[flag]` when `args[key]` is `true`, else nothing.
  static List<String> _flag(
    Map<String, Object?> args,
    String key,
    String flag,
  ) => args[key] == true ? [flag] : const [];

  /// Returns `[option, value]` when `args[key]` is set, else nothing.
  static List<String> _option(
    Map<String, Object?> args,
    String key,
    String option,
  ) => switch (args[key] as String?) {
    final value? => [option, value],
    null => const [],
  };

  List<String> _parsePackagesGet(Map<String, Object?> args) {
    // NOTE: 'directory' is applied as the working directory in
    // [_runToolCommand], not as a positional argument.
    final cliArgs = <String>['packages', 'get'];

    if (args['recursive'] == true) {
      cliArgs.add('--recursive');
    }
    if (args['ignore'] != null) {
      final ignore = (args['ignore']! as String).split(',');
      for (final pkg in ignore) {
        cliArgs.addAll(['--ignore', pkg.trim()]);
      }
    }

    return cliArgs;
  }

  List<String> _parsePackagesCheck(Map<String, Object?> args) {
    // NOTE: 'directory' is applied as the working directory in
    // [_runToolCommand], not as a positional argument.
    final cliArgs = <String>['packages', 'check', 'licenses'];

    return cliArgs;
  }

  Future<CallToolResult> _handleCreate(CallToolRequest request) {
    final args = request.arguments ?? {};
    final cliArgs = _parseCreate(args);
    return _runToolCommand(cliArgs, toolName: 'create', requestArguments: args);
  }

  Future<CallToolResult> _handleTest(CallToolRequest request) {
    final args = request.arguments ?? {};
    if (args['check_ignore'] == true && args['dart'] != true) {
      return Future.value(
        StructuredToolError(
          toolName: 'test',
          reason:
              '"check_ignore" is only supported by the Dart test runner and '
              'requires "dart": true. Flutter\'s test command does not accept '
              '--check-ignore; omit the argument or set "check_ignore": false '
              'for Flutter runs.',
          failureType: ToolFailureType.validation,
          failureReason: ToolFailureReason.invalidInput,
          attemptedArguments: args,
        ).toCallToolResult(),
      );
    }
    final cliArgs = _parseTest(args);
    final timeoutSeconds = (args['timeout_seconds'] as num?)?.toInt();
    return _runToolCommand(
      cliArgs,
      toolName: 'test',
      directory: args['directory'] as String?,
      requestArguments: args,
      timeout: timeoutSeconds != null
          ? Duration(seconds: timeoutSeconds)
          : null,
    );
  }

  Future<CallToolResult> _handlePackagesGet(CallToolRequest request) {
    final args = request.arguments ?? {};
    final cliArgs = _parsePackagesGet(args);
    return _runToolCommand(
      cliArgs,
      toolName: 'packages get',
      directory: args['directory'] as String?,
      requestArguments: args,
    );
  }

  Future<CallToolResult> _handlePackagesCheck(CallToolRequest request) async {
    final args = request.arguments ?? {};

    // Currently, 'packages check' only has 'licenses' as a subcommand
    // Default to checking licenses if not explicitly set to false
    final checkLicenses = args['licenses'] as bool? ?? true;

    if (!checkLicenses) {
      return StructuredToolError(
        toolName: 'packages check licenses',
        reason:
            'No check specified. Currently only "licenses" check is '
            'supported. Set licenses=true to run license checks.',
        failureType: ToolFailureType.validation,
        failureReason: ToolFailureReason.invalidInput,
        attemptedArguments: args,
      ).toCallToolResult();
    }

    final cliArgs = _parsePackagesCheck(args);
    return await _runToolCommand(
      cliArgs,
      toolName: 'packages check licenses',
      directory: args['directory'] as String?,
      requestArguments: args,
    );
  }

  /// Runs a CLI command in-process and returns a [CallToolResult].
  ///
  /// The command is executed inside an [IOOverrides] zone that:
  ///
  /// * redirects `stdout`/`stderr` into a buffer, so the command's mason
  ///   [Logger] output (test results, compile errors, ...) is captured and
  ///   returned in the result instead of leaking onto the real process stdout,
  ///   which is shared with the MCP JSON-RPC stream (the stdio transport
  ///   requires the server MUST NOT write non-MCP content to stdout); and
  /// * sets the current directory to [directory] when provided, so in-process
  ///   commands that resolve their target from `Directory.current` run in the
  ///   right package (`directory` is the working directory, not a positional
  ///   argument).
  ///
  /// When [timeout] is provided, the command is additionally wrapped in a
  /// [ProcessSignalOverrides] zone and a budget timer. On expiry the server
  /// synthesizes a SIGINT through [ProcessSignalOverrides.addSIGINT]; the test
  /// runner's SIGINT handler cancels its subprocess subscription, which kills
  /// the `flutter_tester` process tree. The call then awaits the command's own
  /// unwind to completion before releasing the lock, so [Directory.current] is
  /// only restored once the hung subprocess is gone — a queued call cannot
  /// have its working directory clobbered by a run that was signalled but
  /// kept spawning subprocesses. A `timedOut` flag disambiguates the server's
  /// synthetic SIGINT from a user Ctrl+C (both complete the test command with
  /// [ExitCode.success]).
  ///
  /// See [ToolRun.capture] for why the [Logger] is built inside the zone.
  Future<CallToolResult> _runToolCommand(
    List<String> args, {
    required String toolName,
    String? directory,
    Map<String, Object?>? requestArguments,
    Duration? timeout,
  }) {
    return _lock.run(() async {
      final run = ToolRun(
        toolName: toolName,
        commandString: 'very_good ${args.join(' ')}',
        directory: directory,
        requestArguments: requestArguments,
      );

      // Apply [directory] as the real working directory for the duration of
      // the run, restoring it afterwards. The underlying commands resolve their
      // target package from the process current directory and spawn
      // subprocesses with it, so it must be the real cwd (not just an
      // IOOverrides override, which subprocesses do not honor).
      final previousDirectory = Directory.current;

      try {
        if (directory != null) Directory.current = directory;
        return await _runWithOptionalTimeout(run, args, timeout);
      } on Exception catch (e, stackTrace) {
        return run.resultForException(e, stackTrace);
      } finally {
        if (directory != null) Directory.current = previousDirectory;
      }
    });
  }

  Future<CallToolResult> _runWithOptionalTimeout(
    ToolRun run,
    List<String> args,
    Duration? timeout,
  ) async {
    if (timeout == null) {
      final exitCode = await run.capture(
        (logger) => _commandRunnerBuilder(logger: logger).run(args),
      );
      return run.resultFor(exitCode);
    }

    var timedOut = false;
    // `ProcessSignalOverrides` only inspects `sigintStream` for non-null to
    // decide whether to install the override; the stream itself is never
    // read because the server routes signals through `addSIGINT()`. An empty
    // stream is enough and leaves nothing to clean up.
    final exitCode = await ProcessSignalOverrides.runZoned(() async {
      final commandFuture = run.capture(
        (logger) => _commandRunnerBuilder(logger: logger).run(args),
      );
      final budget = Timer(timeout, () {
        timedOut = true;
        ProcessSignalOverrides.current?.addSIGINT();
      });
      try {
        return await commandFuture;
      } finally {
        budget.cancel();
      }
    }, sigintStream: const Stream<ProcessSignal>.empty());
    return timedOut ? run.resultForTimeout(timeout) : run.resultFor(exitCode);
  }
}
