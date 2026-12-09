import 'dart:math';

import 'package:mason_logger/mason_logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:universal_io/io.dart';
import 'package:very_good_cli/src/test_optimizer/test_plan.dart';

class _MockLogger extends Mock implements Logger;

const String _skipTag = skipVeryGoodOptimizationTag;

void main() {
  late Directory tempDirectory;
  late Logger logger;

  setUp(() {
    tempDirectory = Directory.systemTemp.createTempSync('test_plan');
    logger = _MockLogger();
  });

  tearDown(() => tempDirectory.deleteSync(recursive: true));

  Directory createPackage({String pubspec = 'name: app\n'}) {
    File(p.join(tempDirectory.path, 'pubspec.yaml')).writeAsStringSync(pubspec);
    return Directory(p.join(tempDirectory.path, 'test'))..createSync();
  }

  File writeTest(String path, [String content = 'void main() {}']) =>
      File(p.join(tempDirectory.path, 'test', path))
        ..createSync(recursive: true)
        ..writeAsStringSync(content);

  Future<TestPlan> plan({int? shardIndex, int? totalShards}) => planTests(
    packageRoot: tempDirectory.path,
    logger: logger,
    shardIndex: shardIndex,
    totalShards: totalShards,
  );

  List<String> pathsOf(TestPlan plan) => [for (final t in plan.tests) t.path];

  group('planTests', () {
    test('lists the test files in order, ignoring other files', () async {
      createPackage();
      writeTest('test2_test.dart');
      writeTest('test1_test.dart');
      writeTest('no_test_here.dart');

      final result = await plan();

      expect(pathsOf(result), ['test1_test.dart', 'test2_test.dart']);
      expect(
        result.tests.map((t) => t.identifier).toSet(),
        hasLength(2),
        reason: 'Every test file needs a unique identifier',
      );
      expect(result.tests.map((t) => t.groupArguments), everyElement(isEmpty));
      expect(result.isFlutter, isFalse);
    });

    test('uses POSIX paths for nested test files', () async {
      createPackage();
      writeTest('sub/deep/a_test.dart');

      expect((await plan()).tests.single.path, 'sub/deep/a_test.dart');
    });

    test('detects a Flutter package', () async {
      createPackage(pubspec: 'dependencies:\n  flutter:\n    sdk: flutter');

      expect((await plan()).isFlutter, isTrue);
    });

    test('throws without a pubspec.yaml', () async {
      Directory(p.join(tempDirectory.path, 'test')).createSync();

      await expectLater(plan, throwsA(isA<FileSystemException>()));
    });

    test('keeps tests tagged with the skip tag out of the bundle', () async {
      createPackage();
      writeTest('test1_test.dart');
      writeTest('skip_test.dart', "@Tags(['$_skipTag'])\nlibrary;\n");
      writeTest(
        'other_skip_test.dart',
        "@Tags(['other', '$_skipTag'])\nlibrary;\n",
      );

      final result = await plan();

      expect(pathsOf(result), ['test1_test.dart']);
      expect(result.notOptimizedTests, [
        'other_skip_test.dart',
        'skip_test.dart',
      ]);
    });

    test('keeps nested skipped tests out of the bundle', () async {
      createPackage();
      writeTest('sub/skip_test.dart', "@Tags(['$_skipTag'])\nlibrary;\n");

      final result = await plan();

      expect(result.tests, isEmpty);
      expect(result.notOptimizedTests, ['sub/skip_test.dart']);
    });

    test(
      'does not treat a tag that only contains the skip tag as it',
      () async {
        createPackage();
        writeTest('a_test.dart', "@Tags(['$_skipTag,test'])\nlibrary;\n");

        final result = await plan();

        expect(pathsOf(result), ['a_test.dart']);
        expect(result.notOptimizedTests, isEmpty);
      },
    );

    test('forwards file level annotations as group arguments', () async {
      createPackage();
      writeTest('annotated_test.dart', '''
@Tags(['slow'])
@Timeout(Duration(minutes: 5))
library;

void main() {}
''');

      expect(
        (await plan()).tests.single.groupArguments,
        ", timeout: Timeout(Duration(minutes: 5)), tags: ['slow']",
      );
    });

    test('emits group arguments in a fixed order', () async {
      createPackage();
      writeTest('a_test.dart', '''
@Retry(3)
@Tags(['slow'])
@Skip()
@Timeout.none
@TestOn('vm')
library;
''');

      expect(
        (await plan()).tests.single.groupArguments,
        ", testOn: 'vm', timeout: Timeout.none, skip: true, "
        "tags: ['slow'], retry: 3",
      );
    });

    test('warns about a skip tag package:test would ignore', () async {
      createPackage();
      writeTest(
        'no_directive_test.dart',
        "@Tags(['$_skipTag'])\nvoid main() {}\n",
      );

      final result = await plan();

      expect(pathsOf(result), ['no_directive_test.dart']);
      expect(result.notOptimizedTests, isEmpty);
      verify(
        () => logger.warn(
          any(
            that: allOf(contains('no_directive_test.dart'), contains(_skipTag)),
          ),
        ),
      ).called(1);
    });

    test('leaves out unresolvable annotations and warns', () async {
      createPackage();
      writeTest('unresolvable_test.dart', '''
@Timeout(kSlowSuite)
@Retry(2)
library;

void main() {}
''');

      expect((await plan()).tests.single.groupArguments, ', retry: 2');
      verify(
        () => logger.warn(
          any(
            that: allOf(
              contains('unresolvable_test.dart'),
              contains('@Timeout(kSlowSuite)'),
            ),
          ),
        ),
      ).called(1);
    });

    group('sharding', () {
      void createFiles(int count, {int skipped = 0}) {
        createPackage();
        for (var i = 0; i < count; i++) {
          writeTest('test${i}_test.dart');
        }
        for (var i = 0; i < skipped; i++) {
          writeTest('skip${i}_test.dart', "@Tags(['$_skipTag'])\nlibrary;\n");
        }
      }

      Future<List<String>> shard(int index, int total) async {
        final result = await plan(shardIndex: index, totalShards: total);
        return [...pathsOf(result), ...result.notOptimizedTests];
      }

      test('includes every test without sharding', () async {
        createFiles(3);

        expect(pathsOf(await plan()), hasLength(3));
      });

      test('runs every test exactly once across all shards', () async {
        createFiles(7, skipped: 2);

        final union = [for (var i = 1; i <= 3; i++) ...await shard(i, 3)]
          ..sort();

        expect(
          union,
          [
            for (var i = 0; i < 7; i++) 'test${i}_test.dart',
            for (var i = 0; i < 2; i++) 'skip${i}_test.dart',
          ]..sort(),
        );
      });

      test('shards skipped tests as well', () async {
        createFiles(0, skipped: 4);

        expect(await shard(1, 2), ['skip0_test.dart', 'skip2_test.dart']);
        expect(await shard(2, 2), ['skip1_test.dart', 'skip3_test.dart']);
      });

      test('deals bundled and skipped tests out together', () async {
        createFiles(2, skipped: 3);

        final sizes = [for (var i = 1; i <= 6; i++) (await shard(i, 6)).length];

        expect(sizes, [1, 1, 1, 1, 1, 0]);
      });

      test('is deterministic across runs', () async {
        createFiles(9);

        expect(await shard(2, 4), await shard(2, 4));
      });

      test('balances shards within one file of each other', () async {
        createFiles(10);

        final sizes = [for (var i = 1; i <= 4; i++) (await shard(i, 4)).length];

        expect(sizes.reduce(max) - sizes.reduce(min), lessThanOrEqualTo(1));
      });

      test('yields an empty shard with more shards than tests', () async {
        createFiles(2);

        expect(await shard(3, 3), isEmpty);
      });
    });
  });
}
