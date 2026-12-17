part of 'cli.dart';

/// Type definition for the [flutterTest]/[dartTest] command
/// from 'package:very_good_test_runner`.
typedef VeryGoodTestRunner = Stream<TestEvent> Function({
  List<String>? arguments,
  String? workingDirectory,
  Map<String, String>? environment,
  bool runInShell,
});

/// A Flutter test cache, with or without widget creation tracking.
final _flutterTestCache = RegExp(r'\.cache\.dill(\.track\.dill)?$');

/// Which test runner to use for running tests.
enum TestRunType(
  /// The kind of project the runner tests, as named in messages.
  final String projectKind,
) {
  /// Run tests using `flutter test`.
  flutter('Flutter'),

  /// Run tests using `dart test`.
  dart('Dart');

  /// The command of `package:very_good_test_runner` that runs the tests.
  VeryGoodTestRunner get runner => switch (this) {
    TestRunType.flutter => flutterTest,
    TestRunType.dart => dartTest,
  };

  /// The directory the runner keeps the compiled tests of the package at
  /// [packageRoot] in.
  String testCacheOf(String packageRoot) => switch (this) {
    TestRunType.flutter => p.join(packageRoot, 'build', 'test_cache', 'build'),
    TestRunType.dart => p.join(packageRoot, '.dart_tool', 'test'),
  };

  /// Whether the file named [name] holds tests compiled by the runner.
  bool isTestCache(String name) => switch (this) {
    TestRunType.flutter => _flutterTestCache.hasMatch(name),
    TestRunType.dart => name.startsWith('incremental_kernel'),
  };

  /// The [CoverageReport] of a run of the tests of the package at
  /// [packageRoot].
  CoverageReport coverageReportOf(
    String packageRoot, {
    required CoverageOptions options,
  }) => switch (this) {
    TestRunType.flutter => FlutterCoverageReport(
      packageRoot: packageRoot,
      options: options,
    ),
    TestRunType.dart => DartCoverageReport(
      packageRoot: packageRoot,
      options: options,
    ),
  };
}

/// Thrown when `--ignore` leaves out every package of a run.
class AllPackagesIgnored implements Exception {
  @override
  String toString() => '--ignore leaves out every package.';
}

/// A class to run test command from a CLI command, like `flutter` or `dart`.
///
/// It abstracts common functionalities like the test optimization, coverage
/// collection, and concurrency management.
class TestCLIRunner {
  /// Determines whether the user is targetting test files or not.
  ///
  /// [rest] holds the positional arguments left over after option parsing.
  /// Trailing options are allowed, so bare targets work
  /// (`very_good test test/foo_test.dart`); the `--` option terminator is only
  /// needed for a target that begins with `-`, which would otherwise be read
  /// as an option. Either way the parser strips the `--` out of [rest], so
  /// what arrives here is the targets alone.
  ///
  /// The heuristics used to determine if the user is not targetting test files
  /// are:
  /// * No [rest] arguments are passed.
  /// * Every [rest] argument is an option (i.e. it starts with `-`), which
  ///   only happens when the options were passed through a `--` for the
  ///   underlying test runner.
  ///
  /// See also:
  /// * [What does -- mean in Shell?](https://www.cyberciti.biz/faq/what-does-double-dash-mean-in-ssh-command/)
  static bool isTargettingTestFiles(List<String> rest) {
    if (rest.isEmpty) {
      return false;
    }

    return rest.where((arg) => !arg.startsWith('-')).isNotEmpty;
  }

  /// Validates the `--shard-index` / `--total-shards` combination.
  ///
  /// Returns an error message describing the problem, or `null` when the
  /// configuration is valid.
  ///
  /// [rawShardIndex], [rawTotalShards] and [rawMinCoverage] are the unparsed
  /// command line values, so that "not provided" can be told apart from
  /// "provided but not a number", and an explicit `--min-coverage` from one
  /// inherited from `very_good.yaml`. [optimizePerformance] is the effective
  /// value, after every option that disables the optimizer is accounted for.
  static String? validateSharding({
    required String? rawShardIndex,
    required String? rawTotalShards,
    required String? rawMinCoverage,
    required bool optimizePerformance,
  }) {
    if (rawShardIndex == null && rawTotalShards == null) return null;

    if (rawShardIndex == null || rawTotalShards == null) {
      return '--shard-index and --total-shards must be used together.';
    }

    final totalShards = int.tryParse(rawTotalShards);
    if (totalShards == null || totalShards < 1) {
      return '--total-shards must be a positive integer, '
          'but got "$rawTotalShards".';
    }

    final shardIndex = int.tryParse(rawShardIndex);
    if (shardIndex == null || shardIndex < 1) {
      return '--shard-index must be a positive integer, '
          'but got "$rawShardIndex".';
    }

    if (shardIndex > totalShards) {
      return '--shard-index ($shardIndex) must be less than or equal to '
          '--total-shards ($totalShards).';
    }

    // Sharding partitions the test files consolidated by the optimizer, so it
    // cannot work when the optimization is turned off.
    if (!optimizePerformance) {
      return 'Sharding requires the test optimizer, which is disabled by '
          '--no-optimization, --platform, --update-goldens or by targeting '
          'specific test files.';
    }

    // Each shard only exercises a fraction of the codebase, so its coverage is
    // not representative of the whole suite. Merge the lcov files from every
    // shard and enforce the threshold in a separate job instead.
    if (rawMinCoverage != null) {
      return '--min-coverage cannot be combined with sharding. Collect '
          'coverage per shard with --coverage, merge the lcov reports, then '
          'check the threshold in a separate job.';
    }

    return null;
  }

  /// Validates that the tests can run against [targetPath].
  ///
  /// Logs the problem and returns the exit code to stop with, or returns
  /// `null` when the run can proceed. [rest] are the positional arguments of
  /// the command, [ignore] the values of `--ignore` and [testType] names the
  /// project in the messages.
  static int? validateTarget({
    required String targetPath,
    required bool recursive,
    required bool workspace,
    required List<String> rest,
    required String rawPackageConcurrency,
    required TestRunType testType,
    required Logger logger,
    required Set<String> ignore,
  }) {
    if ((int.tryParse(rawPackageConcurrency) ?? 0) < 1) {
      logger.err('--package-concurrency must be a positive integer.');
      return ExitCode.usage.code;
    }

    if (recursive && workspace) {
      logger.err('Cannot combine --recursive with --workspace.');
      return ExitCode.usage.code;
    }

    if (ignore.isNotEmpty && !recursive && !workspace) {
      logger.err('--ignore needs --recursive or --workspace.');
      return ExitCode.usage.code;
    }

    final multiPackageFlag = recursive ? '--recursive' : '--workspace';
    if ((recursive || workspace) && isTargettingTestFiles(rest)) {
      logger.err('''
Cannot target specific test files together with $multiPackageFlag.
Test targets are resolved against a single package root, so the same path
cannot apply to every package. Drop $multiPackageFlag and run from the package
that contains them.''');
      return ExitCode.usage.code;
    }

    final pubspec = File(p.join(targetPath, 'pubspec.yaml'));
    if (!recursive && !pubspec.existsSync()) {
      logger.err(
        '''
Could not find a pubspec.yaml in $targetPath.
This command should be run from the root of your ${testType.projectKind} project.''',
      );
      return ExitCode.noInput.code;
    }

    return null;
  }

  /// Run tests (`flutter test`).
  /// Returns a list of exit codes for each test process.
  static Future<List<int>> test({
    required Logger logger,
    required TestRunType testType,
    String cwd = '.',
    bool recursive = false,
    bool workspace = false,
    bool collectCoverage = false,
    TestOptimizer optimizer = const TestOptimizer.disabled(),
    Set<String> ignore = const {},
    double? minCoverage,
    bool showUncovered = false,
    String? excludeFromCoverage,
    CoverageCollectionMode collectCoverageFrom = CoverageCollectionMode.imports,
    String? randomSeed,
    bool? forceAnsi,
    List<String>? arguments,
    void Function(String)? stdout,
    void Function(String)? stderr,
    List<String>? reportOn,
    bool checkIgnore = false,
    TestReporter reporter = TestReporter.compact,
    int packageConcurrency = 1,
    @visibleForTesting VeryGoodTestRunner? overrideTestRunner,
  }) async {
    final initialCwd = _absolutePath(cwd);
    // Taken now: the optimizer's hook moves the working directory while other
    // packages run.
    final reportRoot = p.current;

    final testRunner = overrideTestRunner ?? testType.runner;

    final coverageOptions = CoverageOptions(
      collect: collectCoverage,
      collectFrom: collectCoverageFrom,
      minCoverage: minCoverage,
      showUncovered: showUncovered,
      excludeFromCoverage: excludeFromCoverage,
      reportOn: reportOn ?? const ['lib'],
      checkIgnore: checkIgnore,
    );

    Future<int> testPackage(
      String cwd, {
      required Logger logger,
      void Function(String)? out,
      void Function(String)? err,
    }) => _testPackage(
      cwd: cwd,
      initialCwd: initialCwd,
      reportRoot: reportRoot,
      logger: logger,
      testType: testType,
      testRunner: testRunner,
      optimizer: optimizer,
      coverageReport: testType.coverageReportOf(cwd, options: coverageOptions),
      randomSeed: randomSeed,
      forceAnsi: forceAnsi,
      arguments: arguments,
      stdout: out ?? stdout,
      stderr: err ?? stderr,
      reporter: reporter,
    );

    if (!workspace && !recursive) {
      return await _runCommand<int>(
        cmd: (cwd) => testPackage(cwd, logger: logger),
        cwd: cwd,
        ignore: ignore,
        recursive: false,
      );
    }

    final packages = workspace
        ? await Dart.workspacePackages(logger: logger, cwd: cwd)
        : _pubspecDirectories(
            cwd: cwd,
            excludes: (pubspec) => _isInIgnoredDirectory(pubspec, cwd: cwd),
          );
    // The workspace root contains every other package.
    final testCache = workspace
        ? TestCacheStore.ofWorkspace(
            minBy(packages, (package) => p.split(package).length) ?? cwd,
          )
        : null;
    final directories = [
      for (final package in packages)
        if (!ignore.ignoresPackage(p.relative(package, from: cwd)))
          _absolutePath(package),
    ];
    if (directories.isEmpty) throw AllPackagesIgnored();

    // Packages that run at the same time can't share the progress line.
    final packageLogger = min(packageConcurrency, directories.length) > 1
        ? Logger(level: Level.quiet)
        : logger;

    return await _runConcurrently(
      directories,
      limit: packageConcurrency,
      stdout: stdout,
      stderr: stderr,
      cmd: (cwd, {required out, required err}) {
        Future<int> run() =>
            testPackage(cwd, logger: packageLogger, out: out, err: err);
        return testCache?.run(cwd, testType, run) ?? run();
      },
    );
  }

  /// Runs the tests of the single package rooted at [cwd].
  static Future<int> _testPackage({
    required String cwd,
    required String initialCwd,
    required String reportRoot,
    required Logger logger,
    required TestRunType testType,
    required VeryGoodTestRunner testRunner,
    required TestOptimizer optimizer,
    required CoverageReport coverageReport,
    required String? randomSeed,
    required bool? forceAnsi,
    required List<String>? arguments,
    required void Function(String)? stdout,
    required void Function(String)? stderr,
    required TestReporter reporter,
  }) async {
    await coverageReport.clean();

    void noop(String? _) {}
    final workingDirectory = _absolutePath(cwd);
    final path = _displayPath(workingDirectory, from: initialCwd);

    stdout?.call('Running "${testType.name} test" in $path ...\n');

    if (!Directory(p.join(workingDirectory, 'test')).existsSync()) {
      stdout?.call('No test folder found in $path\n');
      return ExitCode.success.code;
    }

    if (randomSeed != null) {
      stdout?.call(
        '''Shuffling test order with --test-randomize-ordering-seed=$randomSeed\n''',
      );
    }
    final optimization = await optimizer.apply(
      packageRoot: workingDirectory,
      logger: logger,
    );

    if (optimization.isEmptyShard) {
      stdout?.call(
        'No tests found for shard ${optimization.shardIndex} in $path\n',
      );
      await optimization.cleanUp();
      // The merge step downstream still expects a report from every
      // shard, so leave an empty one behind.
      await coverageReport.writeEmpty();
      return ExitCode.success.code;
    }

    final eventReporter = _TestEventReporter(
      stdout: stdout ?? noop,
      stderr: stderr ?? noop,
      optimization: optimization,
      cwd: cwd,
      reporter: reporter,
      reportRoot: reportRoot,
    );

    return await _overrideAnsiOutput(
      forceAnsi,
      () =>
          _testCommand(
            cwd: cwd,
            testRunner: testRunner,
            reporter: eventReporter,
            optimization: optimization,
            arguments: [
              ...coverageReport.collectArguments,
              ...?arguments,
              if (randomSeed != null) ...[
                '--test-randomize-ordering-seed',
                randomSeed,
              ],
              ...optimization.testTargets,
            ],
            stdout: stdout ?? noop,
            stderr: stderr ?? noop,
          ).whenComplete(() async {
            TestRunRecorder.current?.recordPackage(eventReporter.results);
            await optimization.cleanUp();
            // A sharded run with every test filtered out collects no
            // coverage, but the merge step downstream still expects a
            // report from every shard. Leave an empty one behind and
            // skip finalize, like [isEmptyShard] does.
            if (eventReporter.exitedWithoutRunningAnyTest &&
                optimization.shardIndex != null) {
              await coverageReport.writeEmpty();
              return;
            }
            // Only a successful run is bound to leave coverage behind. One
            // that was interrupted, or that failed, may not have run any
            // test.
            await coverageReport.finalize(
              reportExpected: eventReporter.exitedSuccessfully,
              stdout: stdout,
            );
          }),
    );
  }

  static String _absolutePath(String path) =>
      Directory(p.normalize(path)).absolute.path;

  /// The path of [workingDirectory] relative to [from], as shown to the user.
  static String _displayPath(String workingDirectory, {required String from}) {
    final relativePath = p.relative(workingDirectory, from: from);
    return relativePath == '.' ? '.' : '.${p.context.separator}$relativePath';
  }

  static T _overrideAnsiOutput<T>(bool? enableAnsiOutput, T Function() body) =>
      enableAnsiOutput == null
      ? body.call()
      : overrideAnsiOutput(enableAnsiOutput, body);

  /// Awaits the exit codes of [runTests] and maps the outcome of the run to
  /// the exit code of the command, logging any failure.
  static Future<int> exitCodeOf(
    Future<List<int>> Function() runTests, {
    required Logger logger,
  }) async {
    try {
      final results = await runTests();
      return results.every((code) => code == ExitCode.success.code)
          ? ExitCode.success.code
          : ExitCode.software.code;
    } on MinCoverageNotMet catch (error) {
      TestRunRecorder.current?.coverageNotMet = error;
      return _handleMinCoverageNotMet(error, logger: logger);
    } on InvalidOptimizationGlob catch (error) {
      logger.err('$error');
      return ExitCode.config.code;
    } on AllPackagesIgnored catch (error) {
      logger.err('$error');
      return ExitCode.usage.code;
    } on Exception catch (error) {
      logger.err('$error');
      return ExitCode.unavailable.code;
    }
  }

  /// Logs [error], along with its uncovered lines when it is asked to list
  /// them and carries any, and
  /// returns the exit code an unmet coverage threshold reports.
  static int _handleMinCoverageNotMet(
    MinCoverageNotMet error, {
    required Logger logger,
  }) {
    final minCoverage = error.minCoverage;
    var decimalPlaces = 2;

    double round(double x) {
      final b = pow(10, decimalPlaces);
      return (x * b).roundToDouble() / b;
    }

    if (error.coverage < minCoverage) {
      var rounded = round(error.coverage);
      while (rounded == minCoverage) {
        decimalPlaces++;
        rounded = round(error.coverage);
      }
    }

    logger.err(
      '''Expected coverage >= ${minCoverage.toStringAsFixed(decimalPlaces)}% but actual is ${error.coverage.toStringAsFixed(decimalPlaces)}%.''',
    );

    final uncoveredLines = error.uncoveredLines;
    if (error.showUncovered && uncoveredLines.isNotEmpty) {
      logger.err(formatUncoveredLines(uncoveredLines));
    }

    return ExitCode.software.code;
  }
}

/// Runs [cmd] on the package [directories], at most [limit] at a time.
///
/// When more than one runs at a time, packages with the most test files start
/// first. Results come back in start order.
Future<List<int>> _runConcurrently(
  List<String> directories, {
  required int limit,
  required void Function(String)? stdout,
  required void Function(String)? stderr,
  required Future<int> Function(
    String cwd, {
    required void Function(String) out,
    required void Function(String) err,
  })
  cmd,
}) async {
  final ordered = [...directories];
  if (limit > 1) {
    final sizes = {for (final path in directories) path: _testFileCount(path)};
    mergeSort(ordered, compare: (a, b) => sizes[b]!.compareTo(sizes[a]!));
  }
  final output = _OrderedOutput(ordered.length, stdout, stderr);
  final results = List<int?>.filled(ordered.length, null);
  var next = 0;
  var failed = false;

  Future<void> worker() async {
    // A signal is sticky: stop starting packages, as [_runSequentially] does.
    while (!failed &&
        !(ProcessSignalOverrides.current?.isSigintEmitted ?? false) &&
        next < ordered.length) {
      final index = next++;
      output.start(index);
      try {
        results[index] = await cmd(
          ordered[index],
          out: (text) => output.write(index, text),
          err: (text) => output.write(index, text, isError: true),
        ).whenComplete(() => output.finish(index));
      } catch (_) {
        failed = true;
        rethrow;
      }
    }
  }

  await Future.wait([
    for (var i = 0; i < min(limit, ordered.length); i++) worker(),
  ]);
  return results.nonNulls.toList();
}

/// The number of test files in the package at [directory], or 0 when they
/// can't be listed: the count only decides which packages start first.
int _testFileCount(String directory) {
  try {
    return Directory(p.join(directory, 'test'))
        .listSync(recursive: true)
        .where((entity) => entity.path.endsWith('_test.dart'))
        .length;
  } on FileSystemException {
    return 0;
  }
}

/// Streams one running package and prints the others once it finishes.
class _OrderedOutput(
  final int count,
  final void Function(String)? _stdout,
  final void Function(String)? _stderr,
) {
  late final List<List<void Function()>> _held = List.generate(
    count,
    (_) => [],
  );
  final _running = <int>[];
  final _finished = <int>[];
  int? _live;

  void start(int index) {
    _running.add(index);
    _live ??= index;
  }

  void write(int index, String text, {bool isError = false}) {
    void emit() => (isError ? _stderr : _stdout)?.call(text);
    if (index == _live) {
      emit();
    } else {
      _held[index].add(emit);
    }
  }

  void finish(int index) {
    _running.remove(index);
    if (index != _live) {
      _finished.add(index);
      return;
    }
    _finished.forEach(_release);
    _finished.clear();
    _live = _running.firstOrNull;
    if (_live case final live?) _release(live);
  }

  void _release(int index) => _held[index]
    ..forEach((emit) => emit())
    ..clear();
}

/// The exit code `dart test` and `flutter test` use when no test ran, for
/// example because `--exclude-tags` filtered out every test.
const _noTestsRanExitCode = 79;

Future<int> _testCommand({
  required void Function(String) stdout,
  required void Function(String) stderr,
  required VeryGoodTestRunner testRunner,
  required _TestEventReporter reporter,
  required TestOptimization optimization,
  String cwd = '.',
  List<String>? arguments,
}) {
  final completer = Completer<int>();
  final sigintWatch =
      ProcessSignalOverrides.current?.sigintWatch ??
      ProcessSignal.sigint.watch();

  final timerSubscription =
      Stream.periodic(
        const Duration(seconds: 1),
        (computationCount) => computationCount,
      ).listen((tick) {
        if (completer.isCompleted) return;
        final timeElapsed = Duration(seconds: tick).formatted();
        stdout('$_clearLine$timeElapsed ...');
      });

  late final StreamSubscription<TestEvent> subscription;
  late final StreamSubscription<ProcessSignal> sigintWatchSubscription;

  sigintWatchSubscription = sigintWatch.listen((_) async {
    await optimization.cleanUp();
    await timerSubscription.cancel();
    await subscription.cancel();
    await sigintWatchSubscription.cancel();
    return completer.complete(ExitCode.success.code);
  });

  // The broadcast [sigintWatch] does not replay events to late listeners, so a
  // SIGINT emitted before this subscription — for example while [_testPackage]
  // awaited [coverageReport.clean] or [optimizer.apply] — would be dropped and
  // the test subprocess would still be spawned and never signalled. Honour the
  // sticky [isSigintEmitted] flag here and tear down before starting the run.
  if (ProcessSignalOverrides.current?.isSigintEmitted ?? false) {
    unawaited(timerSubscription.cancel());
    unawaited(sigintWatchSubscription.cancel());
    completer.complete(ExitCode.success.code);
    return completer.future;
  }

  subscription =
      testRunner(
        workingDirectory: cwd,
        arguments: arguments,
        runInShell: true,
      ).listen(
        (event) {
          // Without progress, the ticks show that the run is alive until the
          // summary is printed. Without ANSI they can't redraw in place, so
          // they would pile up on one line of the log.
          final ticksUntilDone = !reporter.showsProgress && ansiOutputEnabled;
          if (event is DoneTestEvent ||
              (!ticksUntilDone && event.shouldCancelTimer())) {
            unawaited(timerSubscription.cancel());
          }
          reporter.report(event);

          if (event is! ExitTestEvent || completer.isCompleted) return;
          unawaited(timerSubscription.cancel());
          unawaited(subscription.cancel());
          unawaited(sigintWatchSubscription.cancel());
          completer.complete(_exitCodeOfEvent(event, optimization));
        },
        onError: (Object error, StackTrace stackTrace) {
          stderr('$_clearLine$error');
          stderr('$_clearLine$stackTrace');
        },
      );

  return completer.future;
}

/// The exit code a test run that ended with [event] reports.
int _exitCodeOfEvent(ExitTestEvent event, TestOptimization optimization) {
  // A shard can end up holding only tests that the given tags
  // filter out, which is expected and not a failure.
  final noTestsRanInShard =
      optimization.shardIndex != null && event.exitCode == _noTestsRanExitCode;

  return event.exitCode == ExitCode.success.code || noTestsRanInShard
      ? ExitCode.success.code
      : ExitCode.unavailable.code;
}
