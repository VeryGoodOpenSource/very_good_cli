import 'dart:math';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:mason/mason.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as path;
import 'package:universal_io/io.dart';
import 'package:very_good_cli/src/cli/cli.dart';
import 'package:very_good_cli/src/very_good_config/very_good_config.dart';

/// Options for configuring the Flutter test command.
class FlutterTestOptions._({
  /// The number of concurrent test suites run.
  required final String concurrency,

  /// Whether to collect coverage information.
  required final bool collectCoverage,

  /// Whether to enforce a minimum coverage percentage.
  required final double? minCoverage,

  /// Whether to show uncovered lines when coverage is below 100%.
  required final bool showUncovered,

  /// Run only tests that do not have the specified tags.
  required final String? excludeTags,

  /// Run only tests associated with the specified tags.
  required final String? tags,

  /// One or more space-separated globs, relative to the package root, which
  /// will be used to exclude files that match from the coverage.
  required final String? excludeFromCoverage,

  /// How to collect coverage.
  required final CoverageCollectionMode collectCoverageFrom,

  /// The seed to randomize the execution order of test cases within test files.
  required final String? randomSeed,

  /// Whether to apply optimizations for test performance.
  required final bool optimizePerformance,

  /// Globs of test files to keep out of the optimized bundle.
  required final List<String>? excludeOptimization,

  /// Whether "matchesGoldenFile()" calls within your test methods should update
  /// the golden files.
  required final bool updateGoldens,

  /// Whether to stop running tests after the first failure.
  required final bool failFast,

  /// Whether to force ansi output. If not specified, it will maintain the
  /// default behavior based on stdout and stderr.
  required final bool? forceAnsi,

  /// Optional list of dart defines
  required final List<String>? dartDefine,

  /// Optional list of dart define from files
  required final List<String>? dartDefineFromFile,

  /// The platform to run tests on (e.g., 'chrome', 'vm', 'android', 'ios').
  required final String? platform,

  /// An optional list of file paths to report coverage information to.
  required final List<String> reportOn,

  /// Whether to run skipped tests instead of skipping them.
  required final bool runSkipped,

  /// The flavor to build for testing.
  required final String? flavor,

  /// Maximum time to let tests run before killing the process.
  required final Duration? timeout,

  /// Additional reporter that writes test results to a file, expressed as
  /// `<name>:<path>` (e.g. `json:reports/tests.json`).
  required final String? fileReporter,

  /// The raw `--shard-index` value, validated by
  /// [TestCLIRunner.validateSharding].
  required final String? shardIndex,

  /// The raw `--total-shards` value, validated by
  /// [TestCLIRunner.validateSharding].
  required final String? totalShards,

  /// The raw `--min-coverage` value, without the `very_good.yaml` fallback
  /// that [minCoverage] applies, so sharding can reject an explicit threshold
  /// while ignoring an inherited one.
  required final String? rawMinCoverage,

  /// The remaining arguments passed to the test command.
  required final List<String> rest,
}) {
  /// Parses [ArgResults] into a [FlutterTestOptions] instance.
  ///
  /// When [config] is provided, its values are used as defaults for any
  /// option that was not explicitly parsed on the command line.
  factory parse(
    ArgResults argResults, {
    VeryGoodConfig config = VeryGoodConfig.empty,
  }) {
    final testConfig = config.test;

    final concurrency = argResults.resolve(
      'concurrency',
      testConfig.concurrency,
    );
    final collectCoverage = argResults.resolve('coverage', testConfig.coverage);
    final minCoverage = argResults.resolve<String?>(
      'min-coverage',
      testConfig.minCoverage,
    );
    final effectiveMinCoverage = double.tryParse(minCoverage ?? '');
    final showUncovered = argResults.resolve(
      'show-uncovered',
      testConfig.showUncovered,
    );
    final excludeTags = argResults.resolve<String?>(
      'exclude-tags',
      testConfig.excludeTags,
    );
    final tags = argResults.resolve<String?>('tags', testConfig.tags);
    final excludeFromCoverage = argResults.resolve<String?>(
      'exclude-coverage',
      testConfig.excludeCoverage,
    );
    final collectCoverageFrom = argResults.resolve<String>(
      'collect-coverage-from',
      testConfig.collectCoverageFrom,
      fallbackValue: 'imports',
    );
    final effectiveCollectCoverageFrom = CoverageCollectionMode.fromString(
      collectCoverageFrom,
    );
    final randomOrderingSeed =
        argResults['test-randomize-ordering-seed'] as String?;
    final randomSeed = randomOrderingSeed == 'random'
        ? Random().nextInt(4294967295).toString()
        : randomOrderingSeed;
    final optimizePerformance = argResults.resolve(
      'optimization',
      testConfig.optimization.enabled,
    );
    final excludeOptimization = argResults.resolve<List<String>?>(
      'exclude-optimization',
      testConfig.optimization.exclude,
    );
    final updateGoldens = argResults.resolve(
      'update-goldens',
      testConfig.updateGoldens,
    );
    final failFast = argResults.resolve('fail-fast', testConfig.failFast);
    final forceAnsi = argResults['force-ansi'] as bool?;
    final dartDefine = argResults.resolve<List<String>?>(
      'dart-define',
      testConfig.dartDefine,
    );
    final dartDefineFromFile = argResults.resolve<List<String>?>(
      'dart-define-from-file',
      testConfig.dartDefineFromFile,
    );
    final platform = argResults.resolve<String?>(
      'platform',
      testConfig.platform,
    );
    final reportOn = argResults.resolve<List<String>>(
      'report-on',
      testConfig.reportOn,
    );
    final effectiveReportOn = reportOn
        .expand((e) => e.split(RegExp(r'[,\s]+')))
        .where((e) => e.isNotEmpty)
        .toList();

    final runSkipped = argResults.resolve('run-skipped', testConfig.runSkipped);
    final flavor = argResults.resolve<String?>('flavor', testConfig.flavor);
    final timeout = argResults.resolve<String?>('timeout', testConfig.timeout);
    final timeoutSeconds = int.tryParse(timeout ?? '');
    final effectiveTimeout = timeoutSeconds != null
        ? Duration(seconds: timeoutSeconds)
        : null;
    final fileReporter = argResults.resolve<String?>(
      'file-reporter',
      testConfig.fileReporter,
    );
    final shardIndex = argResults['shard-index'] as String?;
    final totalShards = argResults['total-shards'] as String?;
    final rawMinCoverage = argResults['min-coverage'] as String?;
    final rest = argResults.rest;

    return FlutterTestOptions._(
      concurrency: concurrency,
      collectCoverage: collectCoverage,
      minCoverage: effectiveMinCoverage,
      showUncovered: showUncovered,
      excludeTags: excludeTags,
      tags: tags,
      excludeFromCoverage: excludeFromCoverage,
      collectCoverageFrom: effectiveCollectCoverageFrom,
      randomSeed: randomSeed,
      optimizePerformance: optimizePerformance,
      excludeOptimization: excludeOptimization,
      updateGoldens: updateGoldens,
      failFast: failFast,
      forceAnsi: forceAnsi,
      dartDefine: dartDefine,
      dartDefineFromFile: dartDefineFromFile,
      platform: platform,
      reportOn: effectiveReportOn,
      runSkipped: runSkipped,
      flavor: flavor,
      timeout: effectiveTimeout,
      fileReporter: fileReporter,
      shardIndex: shardIndex,
      totalShards: totalShards,
      rawMinCoverage: rawMinCoverage,
      rest: rest,
    );
  }

  /// Whether the test optimizer should run for this invocation.
  ///
  /// It rewrites which suites the runner loads, so it cannot apply to a run
  /// that targets specific test files, updates goldens, or names a platform.
  /// See https://github.com/VeryGoodOpenSource/very_good_cli/issues/1363
  bool get shouldOptimize =>
      optimizePerformance &&
      !TestCLIRunner.isTargettingTestFiles(rest) &&
      !updateGoldens &&
      platform == null;

  /// The coverage threshold the run enforces. A threshold inherited from
  /// `very_good.yaml` only applies to un-sharded runs: a single shard covers a
  /// fraction of the code and would fail it.
  double? get _enforcedMinCoverage => totalShards == null ? minCoverage : null;

  /// Whether the run collects coverage, which enforcing a threshold and
  /// listing the uncovered lines need too.
  bool get _shouldCollectCoverage =>
      collectCoverage || _enforcedMinCoverage != null || showUncovered;

  /// The arguments forwarded to `flutter test`.
  List<String> get _runnerArguments => [
    if (excludeTags != null) ...['-x', excludeTags!],
    if (tags != null) ...['-t', tags!],
    if (updateGoldens) '--update-goldens',
    if (failFast) '--fail-fast',
    if (runSkipped) '--run-skipped',
    if (flavor != null) ...['--flavor', flavor!],
    if (platform != null) ...['--platform', platform!],
    ..._dartDefineArguments,
    if (platform == null) ...['-j', concurrency],
    '--no-pub',
    '--suppress-analytics',
    if (timeout != null) '--timeout=${timeout!.inSeconds}s',
    if (fileReporter != null) '--file-reporter=$fileReporter',
    ...rest,
  ];

  /// The `--dart-define` and `--dart-define-from-file` arguments.
  List<String> get _dartDefineArguments => [
    for (final value in dartDefine ?? const <String>[]) '--dart-define=$value',
    for (final value in dartDefineFromFile ?? const <String>[])
      '--dart-define-from-file=$value',
  ];
}

/// Signature for the [Flutter.installed] method.
typedef FlutterInstalledCommand = Future<bool> Function({
  required Logger logger,
});

/// Signature for the [Flutter.test] method.
typedef FlutterTestCommand = Future<List<int>> Function({
  required Logger logger,
  String cwd,
  bool recursive,
  bool workspace,
  Set<String> ignore,
  bool collectCoverage,
  bool optimizePerformance,
  List<String>? excludeOptimization,
  double? minCoverage,
  bool showUncovered,
  String? excludeFromCoverage,
  CoverageCollectionMode collectCoverageFrom,
  String? randomSeed,
  bool? forceAnsi,
  List<String>? arguments,
  void Function(String)? stdout,
  void Function(String)? stderr,
  List<String>? reportOn,
  int? shardIndex,
  int? totalShards,
  int bundleCount,
  TestReporter reporter,
  int packageConcurrency,
});

/// {@template test_command}
/// `very_good test` command for running tests.
/// {@endtemplate}
class TestCommand({
  required final Logger _logger,
  @visibleForTesting FlutterTestCommand? flutterTest,
  @visibleForTesting FlutterInstalledCommand? flutterInstalled,
}) extends Command<int> {
  /// {@macro test_command}
  this {
    argParser
      ..addFlag(
        'coverage',
        help: 'Whether to collect coverage information.',
        negatable: false,
      )
      ..addFlag(
        'recursive',
        abbr: 'r',
        help: 'Run tests recursively for all nested packages.',
        negatable: false,
      )
      ..addFlag(
        'workspace',
        help: 'Run tests for every package of the Pub workspace.',
        negatable: false,
      )
      ..addOption(
        'reporter',
        defaultsTo: TestReporter.compact.cliName,
        allowed: [for (final reporter in TestReporter.values) reporter.cliName],
        allowedHelp: {
          for (final reporter in TestReporter.values)
            reporter.cliName: reporter.description,
        },
        help: 'How to print the test results.',
      )
      ..addOption(
        'package-concurrency',
        defaultsTo: '1',
        help:
            'The number of packages tested at the same time, with '
            '--workspace or --recursive.',
      )
      ..addMultiOption(
        'ignore',
        help: 'Exclude packages from testing, with --workspace or --recursive.',
      )
      ..addFlag(
        'optimization',
        defaultsTo: true,
        help:
            'Whether to apply optimizations for test performance.\n'
            'Automatically disabled when --platform is specified.\n'
            'Add the `skip_very_good_optimization` tag to specific test files '
            'to disable them individually, or use --exclude-optimization to '
            'exclude them by path.',
      )
      ..addMultiOption(
        'exclude-optimization',
        help:
            'A glob which will be used to exclude matching test files from '
            "the optimized bundle (e.g. 'test/integration'). Excluded files "
            'still run, as their own test suites. Can be passed multiple '
            'times.',
        valueHelp: 'glob',
        splitCommas: false,
      )
      ..addOption(
        'concurrency',
        abbr: 'j',
        defaultsTo: '4',
        help:
            'The number of concurrent test suites run. With optimization on, '
            'the tests are also split into this many bundles. '
            'Automatically set to 1 when --platform is specified.',
      )
      ..addOption(
        'tags',
        abbr: 't',
        help: 'Run only tests associated with the specified tags.',
      )
      ..addOption('exclude-coverage', help: excludeCoverageHelp)
      ..addOption(
        'exclude-tags',
        abbr: 'x',
        help: 'Run only tests that do not have the specified tags.',
      )
      ..addOption(
        'min-coverage',
        help:
            'Whether to enforce a minimum coverage percentage. '
            'Implicitly enables coverage collection when used alone.',
      )
      ..addFlag(
        'show-uncovered',
        help:
            'Whether to show uncovered lines when coverage is below 100%. '
            'Implicitly enables coverage collection when used alone.',
        negatable: false,
      )
      ..addOption(
        'collect-coverage-from',
        help:
            'Whether to collect coverage from imported files only or all '
            'files.',
        allowed: collectCoverageFromAllowedValues,
        defaultsTo: 'imports',
        valueHelp: 'imports|all',
      )
      ..addOption(
        'test-randomize-ordering-seed',
        help:
            'The seed to randomize the execution order of test cases '
            'within test files.',
      )
      ..addFlag(
        'update-goldens',
        help:
            'Whether "matchesGoldenFile()" calls within your test methods '
            'should update the golden files.',
        negatable: false,
      )
      ..addFlag(
        'fail-fast',
        help: 'Stop running tests after the first failure.',
        negatable: false,
      )
      ..addFlag(
        'force-ansi',
        defaultsTo: null,
        help:
            'Whether to force ansi output. If not specified, '
            'it will maintain the default behavior based on stdout and stderr.',
        negatable: false,
      )
      ..addMultiOption(
        'dart-define',
        help:
            'Additional key-value pairs that will be available as constants '
            'from the String.fromEnvironment, bool.fromEnvironment, '
            'int.fromEnvironment, and double.fromEnvironment constructors. '
            'Multiple defines can be passed by repeating '
            '"--dart-define" multiple times.',
        valueHelp: 'foo=bar',
      )
      ..addMultiOption(
        'dart-define-from-file',
        help:
            'The path of a .json or .env file containing key-value pairs '
            'that will be available as environment variables. '
            'These can be accessed using the String.fromEnvironment, '
            'bool.fromEnvironment, and int.fromEnvironment constructors. '
            'Multiple defines can be passed by repeating '
            '"--dart-define-from-file" multiple times. '
            'Entries from "--dart-define" with identical keys take '
            'precedence over entries from these files.',
        valueHelp: 'use-define-config.json|.env',
      )
      ..addOption(
        'platform',
        help: 'The platform to run tests on. ',
        valueHelp: 'chrome|vm|android|ios',
      )
      ..addMultiOption(
        'report-on',
        help:
            'Optional file paths to report coverage information to. '
            'This should be paths relative to the current working directory. '
            'Can be passed multiple times.',
        valueHelp: 'lib/',
      )
      ..addFlag(
        'run-skipped',
        help: 'Run skipped tests instead of skipping them.',
        negatable: false,
      )
      ..addOption(
        'flavor',
        help:
            'Build a custom app flavor as defined by platform-specific build '
            'setup. Supports the use of product flavors in Android Gradle '
            'scripts, and the use of custom Xcode schemes.',
      )
      ..addOption(
        'timeout',
        help:
            'Maximum seconds to let tests run before killing the process. '
            'Useful when tests hang due to an unbounded pumpAndSettle() call.',
        valueHelp: 'seconds',
      )
      ..addOption(
        'file-reporter',
        help:
            'Enable an additional reporter writing test results to a file. '
            'Should be in the form <name>:<path> (e.g. "json:reports/tests.json").',
        valueHelp: 'name:path',
      )
      ..addOption(
        'shard-index',
        help:
            'The 1-based index of the shard to run. '
            'Must be used together with --total-shards. '
            'Requires optimization to be enabled. '
            'When omitted, no sharding is applied.',
        valueHelp: 'index',
      )
      ..addOption(
        'total-shards',
        help:
            'Split the test suite into this many shards and run only the one '
            'selected by --shard-index. Useful to parallelize tests across '
            'multiple CI runners. When omitted, no sharding is applied.',
        valueHelp: 'count',
      );
  }

  final FlutterInstalledCommand _flutterInstalled =
      flutterInstalled ?? Flutter.onPath;
  final FlutterTestCommand _flutterTest = flutterTest ?? Flutter.test;

  @override
  String get description =>
      'Run `flutter test` in a project. (Check '
      'very_good dart test for running `dart test` instead.)';

  @override
  String get name => 'test';

  /// [ArgResults] which can be overridden for testing.
  @visibleForTesting
  ArgResults? argResultOverrides;

  ArgResults get _argResults => argResultOverrides ?? argResults!;

  @override
  Future<int> run() async {
    final targetPath = path.normalize(Directory.current.absolute.path);
    final recursive = _argResults['recursive'] as bool;
    final workspace = _argResults['workspace'] as bool;
    final reporter = TestReporter.parse(_argResults['reporter'] as String?);
    final rawPackageConcurrency = _argResults['package-concurrency'] as String;
    final ignore = (_argResults['ignore'] as List<String>).toSet();

    final targetError = TestCLIRunner.validateTarget(
      targetPath: targetPath,
      recursive: recursive,
      workspace: workspace,
      ignore: ignore,
      rest: _argResults.rest,
      rawPackageConcurrency: rawPackageConcurrency,
      testType: TestRunType.flutter,
      logger: _logger,
    );
    if (targetError != null) return targetError;

    final config = VeryGoodConfig.load(Directory(targetPath), logger: _logger);
    if (config == null) return ExitCode.config.code;

    if (!await _flutterInstalled(logger: _logger)) {
      return ExitCode.success.code;
    }

    final options = FlutterTestOptions.parse(_argResults, config: config);

    final shardingError = TestCLIRunner.validateSharding(
      rawShardIndex: options.shardIndex,
      rawTotalShards: options.totalShards,
      rawMinCoverage: options.rawMinCoverage,
      optimizePerformance: options.shouldOptimize,
    );
    if (shardingError != null) {
      _logger.err(shardingError);
      return ExitCode.usage.code;
    }

    return await _runTests(
      options,
      recursive: recursive,
      workspace: workspace,
      reporter: reporter,
      packageConcurrency: int.parse(rawPackageConcurrency),
      ignore: ignore,
    );
  }

  /// Runs `flutter test` with [options] and maps its outcome to an exit code.
  Future<int> _runTests(
    FlutterTestOptions options, {
    required bool recursive,
    required bool workspace,
    required TestReporter reporter,
    required int packageConcurrency,
    required Set<String> ignore,
  }) {
    return TestCLIRunner.exitCodeOf(
      () => _flutterTest(
        optimizePerformance: options.shouldOptimize,
        excludeOptimization: options.excludeOptimization,
        recursive: recursive,
        workspace: workspace,
        ignore: ignore,
        logger: _logger,
        stdout: _logger.write,
        stderr: _logger.err,
        collectCoverage: options._shouldCollectCoverage,
        minCoverage: options._enforcedMinCoverage,
        showUncovered: options.showUncovered,
        excludeFromCoverage: options.excludeFromCoverage,
        collectCoverageFrom: options.collectCoverageFrom,
        randomSeed: options.randomSeed,
        forceAnsi: options.forceAnsi,
        reportOn: options.reportOn.isEmpty ? null : options.reportOn,
        shardIndex: int.tryParse(options.shardIndex ?? ''),
        totalShards: int.tryParse(options.totalShards ?? ''),
        bundleCount: int.tryParse(options.concurrency) ?? 1,
        reporter: reporter,
        packageConcurrency: packageConcurrency,
        arguments: options._runnerArguments,
      ),
      logger: _logger,
    );
  }
}
