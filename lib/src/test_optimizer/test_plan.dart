import 'package:mason_logger/mason_logger.dart';
import 'package:path/path.dart' as p;
import 'package:universal_io/io.dart';
import 'package:very_good_cli/src/test_optimizer/dart_identifier_generator.dart';
import 'package:very_good_cli/src/test_optimizer/test_metadata.dart';

/// The tag that opts a test file out of the optimized bundle.
const skipVeryGoodOptimizationTag = 'skip_very_good_optimization';

/// A test file the bundle imports, and the `group` call that wraps it.
typedef BundledTest = ({String path, String identifier, String groupArguments});

/// {@template test_plan}
/// What a package's tests are split into: the ones the optimized bundle
/// imports, and the ones kept out of it, which run as their own suites.
/// {@endtemplate}
class const TestPlan({
  /// The test files in the bundle.
  required final List<BundledTest> tests,

  /// The POSIX paths, relative to `test`, of the files kept out of the bundle.
  required final List<String> notOptimizedTests,

  /// Whether the package depends on the Flutter SDK.
  required final bool isFlutter,
}) {
  /// {@macro test_plan}
  this;
}

/// Plans the tests of the package rooted at [packageRoot], or only the shard
/// [shardIndex] (1-based) out of [totalShards] when both are given.
///
/// Test files are sorted and dealt out round-robin, so that the partition is
/// the same on every machine and every shard holds within one file of the
/// others. Files kept out of the bundle, because they are tagged or
/// [isExcluded], are dealt out in the same round.
Future<TestPlan> planTests({
  required String packageRoot,
  required Logger logger,
  int? shardIndex,
  int? totalShards,
  bool Function(String path) isExcluded = _neverExcluded,
}) async {
  final testDirectory = Directory(p.join(packageRoot, 'test'));
  final pubspec = await File(p.join(packageRoot, 'pubspec.yaml'))
      .readAsString();
  final isFlutter = RegExp(
    r'sdk:\s*flutter$',
    multiLine: true,
  ).hasMatch(pubspec);

  final files = testDirectory
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => p.basename(file.path).endsWith('_test.dart'));
  final parsed =
      await Future.wait(
          files.map((file) => _parse(file, testDirectory: testDirectory.path)),
        )
        ..sort((a, b) => a.path.compareTo(b.path));

  final identifiers = DartIdentifierGenerator();
  final tests = <BundledTest>[];
  final notOptimizedTests = <String>[];

  for (final (:path, :content, :metadata) in _shardOf(
    parsed,
    shardIndex: shardIndex,
    totalShards: totalShards,
  )) {
    if (isExcluded(path) ||
        metadata.tagNames.contains(skipVeryGoodOptimizationTag)) {
      notOptimizedTests.add(path);
      continue;
    }

    if (content.contains(skipVeryGoodOptimizationTag)) {
      logger.warn(
        '$path names $skipVeryGoodOptimizationTag but was optimized anyway: '
        "package:test reads @Tags only from the metadata of the file's first "
        'directive.',
      );
    }

    for (final annotation in metadata.droppedAnnotations) {
      logger.warn(
        '$path: left $annotation out of the optimized bundle, which cannot '
        'resolve every name it references.',
      );
    }

    tests.add((
      path: path,
      identifier: identifiers.next(),
      groupArguments: [
        for (final MapEntry(:key, :value) in metadata.arguments.entries)
          ', $key: $value',
      ].join(),
    ));
  }

  return TestPlan(
    tests: tests,
    notOptimizedTests: notOptimizedTests,
    isFlutter: isFlutter,
  );
}

bool _neverExcluded(String path) => false;

typedef _ParsedTest = ({String path, String content, TestMetadata metadata});

Future<_ParsedTest> _parse(File file, {required String testDirectory}) async {
  final content = await file.readAsString();
  return (
    path: p.posix.joinAll(p.split(p.relative(file.path, from: testDirectory))),
    content: content,
    metadata: parseTestMetadata(content, path: file.path),
  );
}

List<T> _shardOf<T>(
  List<T> items, {
  required int? shardIndex,
  required int? totalShards,
}) {
  if (shardIndex == null || totalShards == null) return items;
  return [
    for (var i = shardIndex - 1; i < items.length; i += totalShards) items[i],
  ];
}
