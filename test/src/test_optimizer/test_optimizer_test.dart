import 'dart:io';

import 'package:mason_logger/mason_logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:very_good_cli/src/test_optimizer/test_optimizer.dart';

class _MockProgress extends Mock implements Progress;

class _MockLogger extends Mock implements Logger;

void main() {
  group(TestOptimizer, () {
    late Logger logger;
    late Progress progress;
    late Directory packageRoot;

    File bundle() =>
        File(p.join(packageRoot.path, 'test', testOptimizerFileName));

    void writeTests(List<String> paths) {
      for (final path in paths) {
        File(p.join(packageRoot.path, 'test', path))
          ..createSync(recursive: true)
          ..writeAsStringSync('void main() {}');
      }
    }

    Future<TestOptimization> apply(TestOptimizer optimizer) =>
        optimizer.apply(packageRoot: packageRoot.path, logger: logger);

    setUp(() {
      logger = _MockLogger();
      progress = _MockProgress();
      when(() => logger.progress(any())).thenReturn(progress);

      packageRoot = Directory.systemTemp.createTempSync();
      File(p.join(packageRoot.path, 'pubspec.yaml')).writeAsStringSync('');
      writeTests(['app/view/app_test.dart']);
    });

    tearDown(() => packageRoot.deleteSync(recursive: true));

    group('exclusion globs', () {
      test('names the offending glob when it cannot be parsed', () {
        expect(
          () => TestOptimizer(enabled: true, exclude: const ['test/{']),
          throwsA(
            isA<InvalidOptimizationGlob>().having(
              (e) => e.message,
              'message',
              contains('Invalid exclude-optimization glob `test/{`'),
            ),
          ),
        );
      });

      test('rejects a blank glob', () {
        expect(
          () => TestOptimizer(enabled: true, exclude: const ['  ']),
          throwsA(
            isA<InvalidOptimizationGlob>().having(
              (e) => e.message,
              'message',
              'Expected every exclude-optimization glob to be non-empty.',
            ),
          ),
        );
      });

      test('are compiled before any work happens', () {
        expect(
          () => TestOptimizer(enabled: false, exclude: const ['']),
          throwsA(isA<InvalidOptimizationGlob>()),
        );
      });
    });

    group('.apply', () {
      test('generates nothing and is silent when disabled', () async {
        final optimization = await apply(const TestOptimizer.disabled());

        expect(optimization, same(TestOptimization.none));
        expect(bundle().existsSync(), isFalse);
        verifyZeroInteractions(logger);
      });

      test('reports progress and writes the bundle', () async {
        await apply(TestOptimizer(enabled: true));

        verify(() => logger.progress('Optimizing tests')).called(1);
        verify(() => progress.complete()).called(1);
        expect(
          bundle().readAsStringSync(),
          contains("import 'app/view/app_test.dart' as _a;"),
        );
      });

      test('overwrites a stale bundle', () async {
        bundle().writeAsStringSync('stale');

        await apply(TestOptimizer(enabled: true));

        expect(bundle().readAsStringSync(), isNot(contains('stale')));
      });

      test('completes the progress when planning throws', () async {
        File(p.join(packageRoot.path, 'pubspec.yaml')).deleteSync();

        await expectLater(
          apply(TestOptimizer(enabled: true)),
          throwsA(isA<FileSystemException>()),
        );

        verify(() => progress.complete()).called(1);
      });

      test('carries the tests the plan kept out of the bundle', () async {
        File(p.join(packageRoot.path, 'test', 'tagged_test.dart'))
            .writeAsStringSync(
              "@Tags(['skip_very_good_optimization'])\nlibrary;\n"
              'void main() {}',
            );

        final optimization = await apply(TestOptimizer(enabled: true));

        expect(optimization.serialTests, equals(['tagged_test.dart']));
        expect(
          bundle().readAsStringSync(),
          isNot(contains('tagged_test.dart')),
        );
      });

      test('keeps one shard of the suite in the bundle', () async {
        writeTests(['b_test.dart', 'c_test.dart']);

        final optimization = await apply(
          TestOptimizer(enabled: true, shardIndex: 2, totalShards: 3),
        );

        final content = bundle().readAsStringSync();
        expect(content, contains("'b_test.dart'"));
        expect(content, isNot(contains("'app/view/app_test.dart'")));
        expect(content, isNot(contains("'c_test.dart'")));
        expect(optimization.shardIndex, equals(2));
      });

      test('moves tests matching a glob out of the bundle', () async {
        writeTests([
          'integration/login_test.dart',
          'integration/a/b_test.dart',
        ]);

        final optimization = await apply(
          TestOptimizer(enabled: true, exclude: const ['test/integration']),
        );

        expect(
          optimization.serialTests,
          unorderedEquals([
            'integration/login_test.dart',
            'integration/a/b_test.dart',
          ]),
        );
        final content = bundle().readAsStringSync();
        expect(content, contains("'app/view/app_test.dart'"));
        expect(content, isNot(contains('integration')));
      });

      test('keeps tests the globs do not match in the bundle', () async {
        final optimization = await apply(
          TestOptimizer(enabled: true, exclude: const ['test/integration']),
        );

        expect(optimization.serialTests, isEmpty);
        expect(
          bundle().readAsStringSync(),
          contains("'app/view/app_test.dart'"),
        );
      });

      test('`*` matches top-level tests only', () async {
        writeTests(['login_test.dart', 'integration/login_test.dart']);

        final optimization = await apply(
          TestOptimizer(enabled: true, exclude: const ['test/*_test.dart']),
        );

        expect(optimization.serialTests, equals(['login_test.dart']));
      });
    });

    group('.isEmptyShard', () {
      Future<TestOptimization> shard(int index) => apply(
        TestOptimizer(enabled: true, shardIndex: index, totalShards: 3),
      );

      test('is true when the shard holds no tests at all', () async {
        expect((await shard(3)).isEmptyShard, isTrue);
      });

      test('is false when the shard holds bundled tests', () async {
        expect((await shard(1)).isEmptyShard, isFalse);
      });

      test('is false when the shard only holds tests kept out', () async {
        final optimization = await apply(
          TestOptimizer(
            enabled: true,
            exclude: const ['test/app'],
            shardIndex: 1,
            totalShards: 3,
          ),
        );

        expect(optimization.isEmptyShard, isFalse);
      });

      test('is false for an empty package that is not sharded', () async {
        File(p.join(packageRoot.path, 'test', 'app', 'view', 'app_test.dart'))
            .deleteSync();

        expect((await apply(TestOptimizer(enabled: true))).isEmptyShard, false);
      });

      test('is false when nothing was optimized', () {
        expect(TestOptimization.none.isEmptyShard, isFalse);
      });
    });

    group('.testTargets', () {
      test('is empty when nothing was optimized', () {
        expect(TestOptimization.none.testTargets, isEmpty);
      });

      test('runs the bundle alone', () async {
        expect(
          (await apply(TestOptimizer(enabled: true))).testTargets,
          equals([p.join('test', testOptimizerFileName)]),
        );
      });

      test('runs the bundle before the tests kept out of it', () async {
        writeTests(['integration/login_test.dart']);

        final optimization = await apply(
          TestOptimizer(enabled: true, exclude: const ['test/integration']),
        );

        expect(
          optimization.testTargets,
          equals([
            p.join('test', testOptimizerFileName),
            p.joinAll(['test', 'integration', 'login_test.dart']),
          ]),
        );
      });

      test('skips the bundle once every test has been excluded', () async {
        final optimization = await apply(
          TestOptimizer(enabled: true, exclude: const ['test/app']),
        );

        expect(
          optimization.testTargets,
          equals([
            p.joinAll(['test', 'app', 'view', 'app_test.dart']),
          ]),
        );
      });

      test('runs the bundle when the package has no tests at all', () async {
        File(p.join(packageRoot.path, 'test', 'app', 'view', 'app_test.dart'))
            .deleteSync();

        expect(
          (await apply(TestOptimizer(enabled: true))).testTargets,
          equals([p.join('test', testOptimizerFileName)]),
        );
      });
    });

    group('.resolveReport', () {
      late TestOptimization optimization;

      setUp(() async {
        optimization = await apply(TestOptimizer(enabled: true));
      });

      test('restores the file a bundled test was written in', () {
        expect(
          optimization.resolveReport(
            suitePath: 'test/$testOptimizerFileName',
            testName: 'app/view/app_test.dart renders App',
            groupName: 'app/view/app_test.dart',
          ),
          equals((path: 'test/app/view/app_test.dart', name: 'renders App')),
        );
      });

      test('leaves a suite that is not the bundle alone', () {
        expect(
          optimization.resolveReport(
            suitePath: 'test/integration/login_test.dart',
            testName: 'logs in',
            groupName: 'logs in',
          ),
          equals((path: 'test/integration/login_test.dart', name: 'logs in')),
        );
      });

      test('reports the bundle as-is when it failed to compile', () {
        expect(
          optimization.resolveReport(
            suitePath: 'test/$testOptimizerFileName',
            testName: 'loading test/$testOptimizerFileName',
            groupName: null,
          ),
          equals((
            path: 'test/$testOptimizerFileName',
            name: 'loading test/$testOptimizerFileName',
          )),
        );
      });

      test('reports the bundle as-is for an empty group name', () {
        expect(
          optimization.resolveReport(
            suitePath: 'test/$testOptimizerFileName',
            testName: 'loading',
            groupName: '',
          ),
          equals((path: 'test/$testOptimizerFileName', name: 'loading')),
        );
      });

      test('leaves everything alone when nothing was optimized', () {
        expect(
          TestOptimization.none.resolveReport(
            suitePath: 'test/app_test.dart',
            testName: 'renders App',
            groupName: 'app_test.dart',
          ),
          equals((path: 'test/app_test.dart', name: 'renders App')),
        );
      });
    });

    group('.cleanUp', () {
      test('deletes the generated bundle', () async {
        final optimization = await apply(TestOptimizer(enabled: true));
        expect(bundle().existsSync(), isTrue);

        await optimization.cleanUp();

        expect(bundle().existsSync(), isFalse);
      });

      test('does nothing when nothing was optimized', () async {
        await expectLater(TestOptimization.none.cleanUp(), completes);
      });

      test('is safe to call when the bundle is already gone', () async {
        final optimization = await apply(TestOptimizer(enabled: true));

        await optimization.cleanUp();
        await expectLater(optimization.cleanUp(), completes);
      });
    });
  });
}
