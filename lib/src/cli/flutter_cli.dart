part of 'cli.dart';

/// This class facilitates overriding `ProcessSignal` related behavior.
/// It should be extended by another class in client code with overrides
/// that construct a custom implementation.
///
/// The MCP server uses this to deliver a synthetic SIGINT when a tool call
/// exceeds its wall-clock budget: [_testCommand] already listens on
/// [sigintWatch] and kills the underlying `flutter_tester` subscription on
/// SIGINT, so sending one through here tears down the hung test process tree.
///
/// The [sigintWatch] stream is a broadcast stream so a recursive run — which
/// invokes [_testCommand] once per package and therefore subscribes once per
/// package — does not fail its second subscription. The signal is also sticky:
/// [isSigintEmitted] stays `true` after the first [addSIGINT] call so a loop
/// that iterates packages can short-circuit when a prior iteration has already
/// been signalled (broadcast streams do not buffer events, so a late listener
/// would otherwise miss the signal).
abstract class ProcessSignalOverrides {
  static final _token = Object();
  StreamController<ProcessSignal>? _sigintStreamController;
  bool _sigintEmitted = false;

  /// Returns the current [ProcessSignalOverrides] instance.
  ///
  /// This will return `null` if the current [Zone] does not contain
  /// any [ProcessSignalOverrides].
  ///
  /// See also:
  /// * [ProcessSignalOverrides.runZoned] to provide [ProcessSignalOverrides]
  /// in a fresh [Zone].
  static ProcessSignalOverrides? get current {
    return Zone.current[_token] as ProcessSignalOverrides?;
  }

  /// Runs [body] in a fresh [Zone] using the provided overrides.
  static R runZoned<R>(
    R Function() body, {
    Stream<ProcessSignal>? sigintStream,
  }) {
    final overrides = _ProcessSignalOverridesScope(sigintStream);
    return _asyncRunZoned(body, zoneValues: {_token: overrides});
  }

  /// Provides a custom [Stream] of [ProcessSignal.sigint] events.
  Stream<ProcessSignal>? get sigintWatch;

  /// Whether [addSIGINT] has been called in this scope.
  ///
  /// Once set, this remains `true` for the lifetime of the scope so that a
  /// caller iterating packages can see the signal even after the broadcast
  /// stream has delivered it.
  bool get isSigintEmitted => _sigintEmitted;

  /// Emits a [ProcessSignal.sigint] event on the [sigintWatch] stream.
  ///
  /// If no custom [sigintWatch] stream is provided, this method does nothing.
  void addSIGINT() {
    _sigintEmitted = true;
    _sigintStreamController?.add(ProcessSignal.sigint);
  }
}

class _ProcessSignalOverridesScope(Stream<ProcessSignal>? mockSigintStream)
    extends ProcessSignalOverrides {
  this {
    if (mockSigintStream != null) {
      _sigintStreamController = StreamController<ProcessSignal>.broadcast();
    }
  }

  @override
  Stream<ProcessSignal>? get sigintWatch {
    return _sigintStreamController?.stream;
  }
}

/// Thrown when `flutter pub get` is executed without a `pubspec.yaml`.
class PubspecNotFound implements Exception;

/// Flutter CLI
class Flutter {
  /// Determine whether flutter is installed.
  static Future<bool> installed({required Logger logger}) async {
    try {
      await _Cmd.run('flutter', ['--version'], logger: logger);
      return true;
    } on Exception catch (_) {
      return false;
    }
  }

  /// Determine whether a `flutter` executable can be found on the `PATH`.
  static Future<bool> onPath({
    required Logger logger,
    @visibleForTesting
    ProcessManager processManager = const LocalProcessManager(),
  }) async => processManager.canRun('flutter');

  /// Install dart dependencies (`flutter pub get`).
  static Future<bool> pubGet({
    required Logger logger,
    String cwd = '.',
    bool recursive = false,
    Set<String> ignore = const {},
    Duration timeout = _pubGetTimeout,
  }) async {
    final initialCwd = cwd;

    final result = await _runCommand(
      cmd: (cwd) async {
        final relativePath = p.relative(cwd, from: initialCwd);
        final path = relativePath == '.'
            ? '.'
            : '.${p.context.separator}$relativePath';

        final installProgress = logger.progress(
          'Running "flutter pub get" in $path ',
        );

        try {
          await _verifyGitDependencies(cwd, logger: logger);
        } catch (_) {
          installProgress.fail();
          rethrow;
        }

        try {
          return await _Cmd.run(
            'flutter',
            ['pub', 'get', '--no-example'],
            workingDirectory: cwd,
            logger: logger,
            timeout: timeout,
          );
        } finally {
          installProgress.complete();
        }
      },
      cwd: cwd,
      recursive: recursive,
      ignore: ignore,
    );
    return result.every((e) => e.exitCode == ExitCode.success.code);
  }

  /// Run tests (`flutter test`).
  /// Returns a list of exit codes for each test process.
  static Future<List<int>> test({
    required Logger logger,
    String cwd = '.',
    bool recursive = false,
    bool workspace = false,
    bool collectCoverage = false,
    bool optimizePerformance = false,
    List<String>? excludeOptimization,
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
    GeneratorBuilder buildGenerator = MasonGenerator.fromBundle,
    List<String>? reportOn,
    int? shardIndex,
    int? totalShards,
    int bundleCount = 1,
    TestReporter reporter = TestReporter.compact,
    int packageConcurrency = 1,
  }) {
    return TestCLIRunner.test(
      logger: logger,
      testType: TestRunType.flutter,
      cwd: cwd,
      recursive: recursive,
      workspace: workspace,
      collectCoverage: collectCoverage,
      optimizer: TestOptimizer(
        enabled: optimizePerformance,
        exclude: excludeOptimization,
        buildGenerator: buildGenerator,
        shardIndex: shardIndex,
        totalShards: totalShards,
        bundleCount: bundleCount,
      ),
      ignore: ignore,
      minCoverage: minCoverage,
      showUncovered: showUncovered,
      excludeFromCoverage: excludeFromCoverage,
      collectCoverageFrom: collectCoverageFrom,
      randomSeed: randomSeed,
      forceAnsi: forceAnsi,
      arguments: arguments,
      stdout: stdout,
      stderr: stderr,
      reportOn: reportOn,
      reporter: reporter,
      packageConcurrency: packageConcurrency,
    );
  }
}

/// Ensures all git dependencies are reachable for the pubspec
/// located in the [cwd].
///
/// If any git dependencies are unreachable,
/// an [UnreachableGitDependency] is thrown.
Future<void> _verifyGitDependencies(
  String cwd, {
  required Logger logger,
}) async {
  final pubspec = Pubspec.parse(
    await File(p.join(cwd, 'pubspec.yaml')).readAsString(),
  );

  final dependencies = pubspec.dependencies;
  final devDependencies = pubspec.devDependencies;
  final dependencyOverrides = pubspec.dependencyOverrides;
  final gitDependencies =
      [
            ...dependencies.entries,
            ...devDependencies.entries,
            ...dependencyOverrides.entries,
          ]
          .where((entry) => entry.value is GitDependency)
          .map((entry) => entry.value)
          .cast<GitDependency>()
          .toList();

  await Future.wait(
    gitDependencies.map(
      (dependency) => Git.reachable(dependency.url, logger: logger),
    ),
  );
}

/// Run a command on directories with a `pubspec.yaml`.
Future<List<T>> _runCommand<T>({
  required Future<T> Function(String cwd) cmd,
  required String cwd,
  required bool recursive,
  required Set<String> ignore,
}) async {
  if (!recursive) {
    final pubspec = File(p.join(cwd, 'pubspec.yaml'));
    if (!pubspec.existsSync()) throw PubspecNotFound();

    return [await cmd(cwd)];
  }

  return await _runSequentially(
    _pubspecDirectories(cwd: cwd, excludes: ignore.excludes),
    cmd: cmd,
  );
}

/// The directories below [cwd] with a `pubspec.yaml`, except the ones
/// [excludes] leaves out.
List<String> _pubspecDirectories({
  required String cwd,
  required bool Function(FileSystemEntity pubspec) excludes,
}) {
  final pubspecs = _Cmd.sortedPubspecs(
    where: (entity) => !excludes(entity) && _isPubspec(entity),
    cwd: cwd,
  );

  if (pubspecs.isEmpty) throw PubspecNotFound();

  return [for (final pubspec in pubspecs) pubspec.parent.path];
}

/// Runs [cmd] on each of the package [directories], one after the other.
Future<List<T>> _runSequentially<T>(
  Iterable<String> directories, {
  required Future<T> Function(String cwd) cmd,
}) async {
  final results = <T>[];
  for (final directory in directories) {
    // If a signal (such as the MCP server's wall-clock budget) tore down a
    // prior package's test subprocess, don't start another one — the signal
    // is sticky, so a late listener on the broadcast stream would never see
    // the event anyway.
    if (ProcessSignalOverrides.current?.isSigintEmitted ?? false) break;
    results.add(await cmd(directory));
  }
  return results;
}
