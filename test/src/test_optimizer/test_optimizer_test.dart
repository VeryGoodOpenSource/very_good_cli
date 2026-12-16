import 'dart:io';
import 'dart:math';

import 'package:mason/mason.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:very_good_cli/src/test_optimizer/test_optimizer.dart';

class _MockMasonGenerator extends Mock implements MasonGenerator;

class _MockGeneratorHooks extends Mock implements GeneratorHooks;

class _MockProgress extends Mock implements Progress;

class _MockLogger extends Mock implements Logger;

class _FakeGeneratorTarget extends Fake implements GeneratorTarget;

void main() {
  setUpAll(() {
    registerFallbackValue(_FakeGeneratorTarget());
    registerFallbackValue(FileConflictResolution.prompt);
  });

  group(TestOptimizer, () {
    late Logger logger;
    late Progress progress;
    late GeneratorHooks hooks;
    late MasonGenerator generator;
    late Directory tempDirectory;

    /// The vars the brick's pre-gen hook reports back for a package.
    late Map<String, dynamic> preGenVars;

    tearDown(() => tempDirectory.deleteSync(recursive: true));

    setUp(() {
      tempDirectory = Directory.systemTemp.createTempSync();
      Directory(p.join(tempDirectory.path, 'test')).createSync();
      logger = _MockLogger();
      progress = _MockProgress();
      hooks = _MockGeneratorHooks();
      generator = _MockMasonGenerator();
      preGenVars = <String, dynamic>{
        'tests': <dynamic>[
          {'path': 'app/view/app_test.dart', 'identifier': '_a'},
        ],
        'notOptimizedTests': <dynamic>[],
      };

      when(() => logger.progress(any())).thenReturn(progress);
      when(() => generator.hooks).thenReturn(hooks);
      when(
        () => hooks.preGen(
          vars: any(named: 'vars'),
          onVarsChanged: any(named: 'onVarsChanged'),
          workingDirectory: any(named: 'workingDirectory'),
        ),
      ).thenAnswer((invocation) async {
        (invocation.namedArguments[#onVarsChanged]
                as void Function(Map<String, dynamic> vars))
            .call(preGenVars);
      });
      when(
        () => generator.generate(
          any(),
          vars: any(named: 'vars'),
          fileConflictResolution: any(named: 'fileConflictResolution'),
        ),
      ).thenAnswer((_) async => []);
    });

    TestOptimizer buildOptimizer({List<String>? exclude}) {
      return TestOptimizer(
        enabled: true,
        exclude: exclude,
        buildGenerator: (_) async => generator,
      );
    }

    test('generates one package at a time', () async {
      var active = 0;
      var maxActive = 0;
      when(
        () => hooks.preGen(
          vars: any(named: 'vars'),
          onVarsChanged: any(named: 'onVarsChanged'),
          workingDirectory: any(named: 'workingDirectory'),
        ),
      ).thenAnswer((_) async {
        maxActive = max(maxActive, ++active);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        active--;
      });

      final optimizer = buildOptimizer();
      await Future.wait([
        for (var i = 0; i < 3; i++)
          optimizer.apply(packageRoot: tempDirectory.path, logger: logger),
      ]);

      expect(maxActive, equals(1));
    });

    test('generates the next package after one fails', () async {
      when(
        () => hooks.preGen(
          vars: any(named: 'vars'),
          onVarsChanged: any(named: 'onVarsChanged'),
          workingDirectory: any(named: 'workingDirectory'),
        ),
      ).thenThrow(Exception('oops'));

      final optimizer = buildOptimizer();
      await expectLater(
        optimizer.apply(packageRoot: tempDirectory.path, logger: logger),
        throwsException,
      );
      await expectLater(
        optimizer.apply(packageRoot: tempDirectory.path, logger: logger),
        throwsException,
      );
    });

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
        final optimization = await const TestOptimizer.disabled().apply(
          packageRoot: tempDirectory.path,
          logger: logger,
        );

        expect(optimization, same(TestOptimization.none));
        verifyZeroInteractions(logger);
        verifyZeroInteractions(generator);
      });

      test('reports progress and overwrites the bundle', () async {
        await buildOptimizer().apply(
          packageRoot: tempDirectory.path,
          logger: logger,
        );

        verify(() => logger.progress('Optimizing tests')).called(1);
        verify(() => progress.complete()).called(1);
        verify(
          () => hooks.preGen(
            vars: <String, dynamic>{'package-root': tempDirectory.path},
            onVarsChanged: any(named: 'onVarsChanged'),
            workingDirectory: tempDirectory.path,
          ),
        ).called(1);
        verify(
          () => generator.generate(
            any(),
            vars: preGenVars,
            fileConflictResolution: FileConflictResolution.overwrite,
          ),
        ).called(1);
      });

      test('completes the progress when generation throws', () async {
        when(
          () => generator.generate(
            any(),
            vars: any(named: 'vars'),
            fileConflictResolution: any(named: 'fileConflictResolution'),
          ),
        ).thenThrow(Exception('oops'));

        await expectLater(
          buildOptimizer().apply(
            packageRoot: tempDirectory.path,
            logger: logger,
          ),
          throwsException,
        );
        verify(() => progress.complete()).called(1);
      });

      test('carries the tests the hook kept out of the bundle', () async {
        preGenVars['notOptimizedTests'] = <dynamic>['tagged_test.dart'];

        final optimization = await buildOptimizer().apply(
          packageRoot: tempDirectory.path,
          logger: logger,
        );

        expect(optimization.packageRoot, equals(tempDirectory.path));
        expect(optimization.serialTests, equals(['tagged_test.dart']));
      });

      test('forwards the shard to the hook', () async {
        final optimization = await TestOptimizer(
          enabled: true,
          buildGenerator: (_) async => generator,
          shardIndex: 2,
          totalShards: 3,
        ).apply(packageRoot: tempDirectory.path, logger: logger);

        verify(
          () => hooks.preGen(
            vars: {
              'package-root': tempDirectory.path,
              'shard-index': 2,
              'total-shards': 3,
            },
            onVarsChanged: any(named: 'onVarsChanged'),
            workingDirectory: tempDirectory.path,
          ),
        ).called(1);
        expect(optimization.shardIndex, equals(2));
      });

      test('leaves the shard vars out when not sharding', () async {
        final optimization = await buildOptimizer().apply(
          packageRoot: tempDirectory.path,
          logger: logger,
        );

        verify(
          () => hooks.preGen(
            vars: {'package-root': tempDirectory.path},
            onVarsChanged: any(named: 'onVarsChanged'),
            workingDirectory: tempDirectory.path,
          ),
        ).called(1);
        expect(optimization.shardIndex, isNull);
      });

      test('moves tests matching a glob out of the bundle', () async {
        preGenVars['tests'] = <dynamic>[
          {
            'path': 'app/view/app_test.dart',
            'identifier': '_a',
            'groupArguments': ", tags: ['slow']",
          },
          {
            'path': 'integration/login_test.dart',
            'identifier': '_b',
            'groupArguments': '',
          },
        ];

        final optimization = await buildOptimizer(
          exclude: const ['test/integration'],
        ).apply(packageRoot: tempDirectory.path, logger: logger);

        expect(
          optimization.serialTests,
          equals(['integration/login_test.dart']),
        );
        verify(
          () => generator.generate(
            any(),
            vars: <String, dynamic>{
              'tests': [
                {
                  'path': 'app/view/app_test.dart',
                  'identifier': '_a',
                  'groupArguments': ", tags: ['slow']",
                },
              ],
              'notOptimizedTests': ['integration/login_test.dart'],
            },
            fileConflictResolution: FileConflictResolution.overwrite,
          ),
        ).called(1);
      });

      test('keeps tests the globs do not match in the bundle', () async {
        final optimization = await buildOptimizer(
          exclude: const ['test/integration'],
        ).apply(packageRoot: tempDirectory.path, logger: logger);

        expect(optimization.serialTests, isEmpty);
        expect(
          optimization.testTargets,
          equals([p.join('test', testOptimizerFileName)]),
        );
      });

      test('`**` matches nested tests only', () async {
        preGenVars['tests'] = <dynamic>[
          {'path': 'root_test.dart', 'identifier': '_a'},
          {'path': 'nested/deep_test.dart', 'identifier': '_b'},
        ];

        final optimization = await buildOptimizer(exclude: const ['test/*/**'])
            .apply(packageRoot: tempDirectory.path, logger: logger);

        expect(optimization.serialTests, equals(['nested/deep_test.dart']));
      });

      test('leaves the hook vars alone when there are no globs', () async {
        await buildOptimizer().apply(
          packageRoot: tempDirectory.path,
          logger: logger,
        );

        verify(
          () => generator.generate(
            any(),
            vars: preGenVars,
            fileConflictResolution: FileConflictResolution.overwrite,
          ),
        ).called(1);
      });

      test('leaves the hook vars alone when it reported no tests', () async {
        preGenVars.remove('tests');

        await buildOptimizer(exclude: const ['test/integration'])
            .apply(packageRoot: tempDirectory.path, logger: logger);

        verify(
          () => generator.generate(
            any(),
            vars: preGenVars,
            fileConflictResolution: FileConflictResolution.overwrite,
          ),
        ).called(1);
      });
    });

    group('.apply with several bundles', () {
      late List<Map<String, dynamic>> generatedVars;

      Map<String, dynamic> varsOf(List<String> tests, {List<String>? serial}) =>
          {
            'tests': [
              for (final test in tests) {'path': test, 'identifier': '_$test'},
            ],
            'notOptimizedTests': serial ?? <String>[],
          };

      List<String> pathsOf(Map<String, dynamic> vars) => [
        for (final test in vars['tests'] as List<dynamic>)
          (test as Map<String, dynamic>)['path'] as String,
      ];

      setUp(() {
        generatedVars = [];
        when(
          () => generator.generate(
            any(),
            vars: any(named: 'vars'),
            fileConflictResolution: any(named: 'fileConflictResolution'),
          ),
        ).thenAnswer((invocation) async {
          generatedVars.add(
            invocation.namedArguments[#vars] as Map<String, dynamic>,
          );
          File(p.join(tempDirectory.path, 'test', testOptimizerFileName))
              .createSync();
          return [];
        });
      });

      Future<TestOptimization> apply(
        Map<String, dynamic> vars, {
        required int bundleCount,
      }) {
        preGenVars = vars;
        return TestOptimizer(
          enabled: true,
          buildGenerator: (_) async => generator,
          bundleCount: bundleCount,
        ).apply(packageRoot: tempDirectory.path, logger: logger);
      }

      File bundle(String name) =>
          File(p.join(tempDirectory.path, 'test', name));

      test('runs the hook once and deals the tests out', () async {
        await apply(varsOf(['a', 'b', 'c', 'd', 'e']), bundleCount: 2);

        verify(
          () => hooks.preGen(
            vars: any(named: 'vars'),
            onVarsChanged: any(named: 'onVarsChanged'),
            workingDirectory: any(named: 'workingDirectory'),
          ),
        ).called(1);
        expect(generatedVars.map(pathsOf), [
          ['a', 'c', 'e'],
          ['b', 'd'],
        ]);
      });

      test('names every bundle apart and targets them all', () async {
        final optimization = await apply(varsOf(['a', 'b']), bundleCount: 2);

        expect(bundle('.test_optimizer_1.dart').existsSync(), isTrue);
        expect(bundle('.test_optimizer_2.dart').existsSync(), isTrue);
        expect(bundle(testOptimizerFileName).existsSync(), isFalse);
        expect(
          optimization.testTargets,
          equals([
            p.join('test', '.test_optimizer_1.dart'),
            p.join('test', '.test_optimizer_2.dart'),
          ]),
        );
      });

      test(
        'uses the single-bundle name when there are fewer tests than bundles',
        () async {
          final optimization = await apply(varsOf(['a']), bundleCount: 3);

          expect(generatedVars, hasLength(1));
          expect(bundle(testOptimizerFileName).existsSync(), isTrue);
          expect(
            optimization.testTargets,
            equals([p.join('test', testOptimizerFileName)]),
          );
        },
      );

      test('generates one bundle when there are no tests', () async {
        final optimization = await apply(varsOf([]), bundleCount: 3);

        expect(generatedVars, hasLength(1));
        expect(
          optimization.testTargets,
          equals([p.join('test', testOptimizerFileName)]),
        );
      });

      test('keeps the tests left out of the bundles as targets', () async {
        final optimization = await apply(
          varsOf(['a', 'b'], serial: ['x_test.dart']),
          bundleCount: 2,
        );

        expect(
          optimization.testTargets,
          contains(p.join('test', 'x_test.dart')),
        );
      });

      test('cleans up every bundle', () async {
        final optimization = await apply(varsOf(['a', 'b']), bundleCount: 2);
        await optimization.cleanUp();

        expect(bundle('.test_optimizer_1.dart').existsSync(), isFalse);
        expect(bundle('.test_optimizer_2.dart').existsSync(), isFalse);
      });

      test('deletes the bundles it wrote when one fails', () async {
        var calls = 0;
        when(
          () => generator.generate(
            any(),
            vars: any(named: 'vars'),
            fileConflictResolution: any(named: 'fileConflictResolution'),
          ),
        ).thenAnswer((_) async {
          File(p.join(tempDirectory.path, 'test', testOptimizerFileName))
              .createSync();
          if (++calls == 2) throw Exception('oops');
          return [];
        });

        await expectLater(
          apply(varsOf(['a', 'b']), bundleCount: 2),
          throwsException,
        );

        expect(bundle('.test_optimizer_1.dart').existsSync(), isFalse);
        expect(bundle(testOptimizerFileName).existsSync(), isFalse);
      });

      test('reports a test back onto its file from any bundle', () async {
        final optimization = await apply(varsOf(['a', 'b']), bundleCount: 2);

        expect(
          optimization.resolveReport(
            suitePath: 'test/.test_optimizer_2.dart',
            testName: 'b_test.dart renders',
            groupName: 'b_test.dart',
          ),
          equals((path: 'test/b_test.dart', name: 'renders')),
        );
      });

      test('keeps at least one bundle', () {
        expect(
          TestOptimizer(enabled: true, bundleCount: 0),
          isA<TestOptimizer>(),
        );
      });
    });

    group('.isEmptyShard', () {
      Future<TestOptimization> shard(int index) {
        return TestOptimizer(
          enabled: true,
          buildGenerator: (_) async => generator,
          shardIndex: index,
          totalShards: 3,
        ).apply(packageRoot: tempDirectory.path, logger: logger);
      }

      test('is true when the shard holds no tests at all', () async {
        preGenVars['tests'] = <dynamic>[];

        expect((await shard(3)).isEmptyShard, isTrue);
      });

      test('is false when the shard holds bundled tests', () async {
        expect((await shard(1)).isEmptyShard, isFalse);
      });

      test('is false when the shard only holds tests kept out', () async {
        preGenVars['tests'] = <dynamic>[];
        preGenVars['notOptimizedTests'] = <dynamic>['tagged_test.dart'];

        expect((await shard(2)).isEmptyShard, isFalse);
      });

      test('is false for an empty package that is not sharded', () async {
        preGenVars['tests'] = <dynamic>[];

        final optimization = await buildOptimizer().apply(
          packageRoot: tempDirectory.path,
          logger: logger,
        );

        expect(optimization.isEmptyShard, isFalse);
      });

      test('is false when nothing was optimized', () {
        expect(TestOptimization.none.isEmptyShard, isFalse);
      });
    });

    group('.testTargets', () {
      Future<TestOptimization> optimize({List<String>? exclude}) {
        return buildOptimizer(exclude: exclude)
            .apply(packageRoot: tempDirectory.path, logger: logger);
      }

      test('is empty when nothing was optimized', () {
        expect(TestOptimization.none.testTargets, isEmpty);
      });

      test('runs the bundle alone', () async {
        expect(
          (await optimize()).testTargets,
          equals([p.join('test', testOptimizerFileName)]),
        );
      });

      test('runs the bundle before the tests kept out of it', () async {
        preGenVars['notOptimizedTests'] = <dynamic>['tagged_test.dart'];

        expect(
          (await optimize()).testTargets,
          equals([
            p.join('test', testOptimizerFileName),
            p.join('test', 'tagged_test.dart'),
          ]),
        );
      });

      test('skips the bundle once every test has been excluded', () async {
        preGenVars['tests'] = <dynamic>[
          {'path': 'integration/login_test.dart', 'identifier': '_a'},
        ];

        expect(
          (await optimize(exclude: const ['test/integration'])).testTargets,
          equals([
            p.joinAll(['test', 'integration', 'login_test.dart']),
          ]),
        );
      });

      test('runs the bundle when the package has no tests at all', () async {
        preGenVars['tests'] = <dynamic>[];

        expect(
          (await optimize()).testTargets,
          equals([p.join('test', testOptimizerFileName)]),
        );
      });

      test('runs the bundle when the hook reported no tests key', () async {
        preGenVars.remove('tests');

        expect(
          (await optimize()).testTargets,
          equals([p.join('test', testOptimizerFileName)]),
        );
      });
    });

    group('.resolveReport', () {
      late TestOptimization optimization;

      setUp(() async {
        optimization = await buildOptimizer().apply(
          packageRoot: tempDirectory.path,
          logger: logger,
        );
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
        final bundle = File(
          p.join(tempDirectory.path, 'test', testOptimizerFileName),
        )..createSync();

        final optimization = await buildOptimizer().apply(
          packageRoot: tempDirectory.path,
          logger: logger,
        );
        await optimization.cleanUp();

        expect(bundle.existsSync(), isFalse);
      });

      test('does nothing when nothing was optimized', () async {
        await expectLater(TestOptimization.none.cleanUp(), completes);
      });

      test('is safe to call when the bundle is already gone', () async {
        final optimization = await buildOptimizer().apply(
          packageRoot: tempDirectory.path,
          logger: logger,
        );

        await optimization.cleanUp();
        await expectLater(optimization.cleanUp(), completes);
      });
    });
  });
}
