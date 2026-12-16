/// Collapses a package's test files into a few generated
/// entrypoints, `test/.test_optimizer.dart` (or `.test_optimizer_<n>.dart`
/// when there is more than one), so the runner compiles a few bundles instead
/// of every file and still loads them concurrently.
///
/// The entrypoint is a build artifact, written before the run and deleted
/// after it. Results come back attributed to it, which
/// [TestOptimization.resolveReport] undoes before a user sees them.
library;

import 'dart:async';
import 'dart:math';

import 'package:glob/glob.dart';
import 'package:mason/mason.dart';
import 'package:path/path.dart' as p;
import 'package:universal_io/io.dart';
import 'package:very_good_cli/src/cli/templates/templates.dart';

/// A method which returns a [Future<MasonGenerator>] given a [MasonBundle].
typedef GeneratorBuilder = Future<MasonGenerator> Function(MasonBundle);

/// The name of the file the optimizer generates, inside a package's `test`
/// directory.
const testOptimizerFileName = '.test_optimizer.dart';

/// Matches the name of any generated bundle.
final testOptimizerBundlePattern = RegExp(r'\.test_optimizer(_\d+)?\.dart');

/// The name of the [index]th (1-based) of [count] bundles.
String testOptimizerBundleName(int index, {required int count}) =>
    count == 1 ? testOptimizerFileName : '.test_optimizer_$index.dart';

/// {@template invalid_optimization_glob}
/// Thrown when an exclude-optimization glob cannot be compiled.
///
/// Distinct from a plain [FormatException] so callers can tell a bad glob,
/// which the user must fix in `very_good.yaml` or on the command line, apart
/// from the malformed input a test run reports on its own.
/// {@endtemplate}
class const InvalidOptimizationGlob(super.message) extends FormatException {
  /// {@macro invalid_optimization_glob}
  this;
}

extension on String {
  /// Compiles a single exclusion glob, matched in [p.posix] because test paths
  /// are always POSIX.
  Glob get toGlob {
    if (trim().isEmpty) {
      throw const InvalidOptimizationGlob(
        'Expected every exclude-optimization glob to be non-empty.',
      );
    }
    try {
      return Glob(this, context: p.posix, recursive: true);
    } on FormatException catch (error) {
      throw InvalidOptimizationGlob(
        'Invalid exclude-optimization glob `$this`: ${error.message}',
      );
    }
  }
}

/// {@template test_optimizer}
/// Collapses a package's test files into a single generated entrypoint so the
/// test runner compiles and loads one suite instead of one per file.
///
/// Configuration is per test run, while [apply] is per package, so a single
/// optimizer serves every package of a `--recursive` run.
/// {@endtemplate}
class const TestOptimizer._(
  final bool _enabled,
  final List<Glob> _exclusions,
  final GeneratorBuilder _buildGenerator, {

  /// The 1-based shard to keep out of [totalShards], or `null` to keep every
  /// test. The brick's pre-gen hook deals the sorted test files out
  /// round-robin, so every shard holds a disjoint slice of the suite.
  final int? shardIndex,

  /// The number of shards the suite is split into, or `null` when not
  /// sharding.
  final int? totalShards,

  /// The number of bundles the suite is split into, which the runner loads
  /// concurrently.
  final int bundleCount = 1,
}) {
  /// {@macro test_optimizer}
  new({
    required bool enabled,
    List<String>? exclude,
    GeneratorBuilder buildGenerator = MasonGenerator.fromBundle,
    int? shardIndex,
    int? totalShards,
    int bundleCount = 1,
  }) : this._(
         enabled,
         (exclude ?? const <String>[]).map((str) => str.toGlob).toList(),
         buildGenerator,
         shardIndex: shardIndex,
         totalShards: totalShards,
         bundleCount: max(1, bundleCount),
       );

  /// An optimizer that generates nothing and always yields
  /// [TestOptimization.none].
  const new disabled()
    : this._(false, const <Glob>[], MasonGenerator.fromBundle);

  /// Generates the entrypoint for the package rooted at [packageRoot], which
  /// must be absolute: the brick's pre-gen hook resolves the package's `test`
  /// directory and `pubspec.yaml` from it.
  ///
  /// Returns [TestOptimization.none] when this optimizer is disabled, in which
  /// case nothing is written and [logger] is untouched.
  Future<TestOptimization> apply({
    required String packageRoot,
    required Logger logger,
  }) async {
    if (!_enabled) return TestOptimization.none;

    final previous = _generating;
    final generated = Completer<void>();
    _generating = generated.future;
    await previous;
    try {
      return await _apply(packageRoot: packageRoot, logger: logger);
    } finally {
      generated.complete();
    }
  }

  /// The last generation started. The brick's hook changes the process's
  /// working directory, so packages are generated one at a time.
  static Future<void> _generating = Future.value();

  Future<TestOptimization> _apply({
    required String packageRoot,
    required Logger logger,
  }) async {
    final progress = logger.progress('Optimizing tests');
    var vars = <String, dynamic>{
      'package-root': packageRoot,
      'shard-index': ?shardIndex,
      'total-shards': ?totalShards,
    };
    final bundles = <String>[];
    try {
      final generator = await _buildGenerator(testOptimizerBundle);
      await generator.hooks.preGen(
        vars: vars,
        onVarsChanged: (updated) => vars = updated,
        workingDirectory: packageRoot,
      );
      vars = _exclude(vars);

      final deals = _deal(vars['tests'] as List<dynamic>?);
      for (final (index, tests) in deals.indexed) {
        await generator.generate(
          DirectoryGeneratorTarget(Directory(packageRoot)),
          vars: {...vars, 'tests': ?tests},
          fileConflictResolution: FileConflictResolution.overwrite,
        );
        final name = testOptimizerBundleName(index + 1, count: deals.length);
        if (name != testOptimizerFileName) {
          await File(p.join(packageRoot, 'test', testOptimizerFileName))
              .rename(p.join(packageRoot, 'test', name));
        }
        bundles.add(name);
      }
    } on Object {
      await TestOptimization._(
        false,
        packageRoot: packageRoot,
        bundles: {...bundles, testOptimizerFileName}.toList(),
      ).cleanUp();
      rethrow;
    } finally {
      progress.complete();
    }

    final tests = vars['tests'] as List<dynamic>?;
    final hasOptimizedTests = tests?.isNotEmpty ?? true;

    return TestOptimization._(
      hasOptimizedTests,
      packageRoot: packageRoot,
      shardIndex: shardIndex,
      serialTests: [
        ...?(vars['notOptimizedTests'] as List<dynamic>?)?.map(
          (test) => test.toString(),
        ),
      ],
      bundles: bundles,
    );
  }

  /// Deals [tests] round-robin over at most [bundleCount] bundles, leaving
  /// out the ones that would be empty.
  List<List<dynamic>?> _deal(List<dynamic>? tests) {
    if (tests == null || tests.isEmpty || bundleCount == 1) return [tests];
    return [
      for (var i = 0; i < min(bundleCount, tests.length); i++)
        [for (var j = i; j < tests.length; j += bundleCount) tests[j]],
    ];
  }

  /// Moves every test matching [_exclusions] out of `vars['tests']` and into
  /// `vars['notOptimizedTests']`, so it runs as its own suite.
  ///
  /// [vars] comes from `bricks/test_optimizer/hooks/lib/pre_gen.dart`, which
  /// keeps the two lists disjoint. Globs are recursive and match each test's
  /// package relative POSIX path.
  Map<String, dynamic> _exclude(Map<String, dynamic> vars) {
    final tests = vars['tests'] as List<dynamic>?;
    if (_exclusions.isEmpty || tests == null) return vars;

    final notOptimizedTests = [...?vars['notOptimizedTests'] as List<dynamic>?];
    final optimizedTests = <dynamic>[];

    for (final test in tests) {
      final path = (test as Map<dynamic, dynamic>)['path'] as String;
      if (_exclusions.any((glob) => glob.matches('test/$path'))) {
        notOptimizedTests.add(path);
      } else {
        optimizedTests.add(test);
      }
    }

    return {
      ...vars,
      'tests': optimizedTests,
      'notOptimizedTests': notOptimizedTests,
    };
  }
}

/// {@template test_optimization}
/// The outcome of applying a [TestOptimizer] to a single package.
/// {@endtemplate}
class const TestOptimization._(
  final bool _hasOptimizedTests, {

  /// Absolute path of the package the bundle was generated for, or `null` when
  /// nothing was generated.
  final String? packageRoot,

  /// The shard the bundle was generated for, or `null` when the run is not
  /// sharded.
  final int? shardIndex,

  /// Test files kept out of the bundle, which run as their own suites.
  final List<String> serialTests = const <String>[],

  /// The names of the generated bundles, inside the `test` directory.
  final List<String> bundles = const [testOptimizerFileName],
}) {
  /// The outcome of a run in which nothing was optimized.
  static const none = TestOptimization._(false);

  /// Whether a sharded run ended up with nothing to do, which happens when
  /// there are more shards than test files. That is not a failure: the runner
  /// reports success instead of letting the test runner exit with "No tests
  /// were found", which would fail the CI job.
  bool get isEmptyShard =>
      shardIndex != null && !_hasOptimizedTests && serialTests.isEmpty;

  /// The paths to append to the test runner's arguments, empty for [none].
  List<String> get testTargets {
    if (packageRoot == null) return const [];
    return [
      if (_hasOptimizedTests || serialTests.isEmpty)
        for (final bundle in bundles) p.join('test', bundle),
      // The hook emits POSIX paths; keep the argument native.
      for (final test in serialTests)
        p.joinAll(['test', ...p.posix.split(test)]),
    ];
  }

  /// Rewrites a location reported by the runner back onto the test file it came
  /// from, using [groupName], the outermost non-empty group of the test, which
  /// the bundle names after that file's path relative to `test`.
  ({String path, String name}) resolveReport({
    required String suitePath,
    required String testName,
    required String? groupName,
  }) {
    if (groupName == null || groupName.isEmpty) {
      return (path: suitePath, name: testName);
    }
    if (!suitePath.contains(testOptimizerBundlePattern)) {
      return (path: suitePath, name: testName);
    }
    return (
      path: suitePath.replaceFirst(testOptimizerBundlePattern, groupName),
      name: testName.replaceFirst(groupName, '').trim(),
    );
  }

  /// Deletes the generated bundle, if any.
  ///
  /// Never throws: this runs once the test run already has a result, and a
  /// leftover build artifact must not replace it. Both the run's completion
  /// and a `SIGINT` clean up, so losing the race to the other is expected.
  Future<void> cleanUp() async {
    final root = packageRoot;
    if (root == null) return;
    for (final name in bundles) {
      try {
        await File(p.join(root, 'test', name)).delete();
      } on FileSystemException {
        // The bundle is already gone, or cannot be removed.
      }
    }
  }
}
