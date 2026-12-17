// Expected usage of the plugin will need to be adjacent strings due to format.
// ignore_for_file: no_adjacent_strings_in_list

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:mason/mason.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:stack_trace/stack_trace.dart' as stack_trace;
import 'package:test/test.dart';
import 'package:very_good_cli/src/cli/cli.dart';
import 'package:very_good_test_runner/very_good_test_runner.dart';

import '../../fixtures/fixtures.dart';

class _MockMasonGenerator extends Mock implements MasonGenerator;

class _MockGeneratorHooks extends Mock implements GeneratorHooks;

class _MockProgress extends Mock implements Progress;

class _MockLogger extends Mock implements Logger;

class _FakeGeneratorTarget extends Fake implements GeneratorTarget;

void main() {
  group(TestRunType, () {
    test('runs the tests with the command of its runner', () {
      expect(TestRunType.flutter.runner, equals(flutterTest));
      expect(TestRunType.dart.runner, equals(dartTest));
    });

    test('keeps the coverage the way its runner writes it', () {
      const options = CoverageOptions();

      expect(
        TestRunType.flutter.coverageReportOf('.', options: options),
        isA<FlutterCoverageReport>(),
      );
      expect(
        TestRunType.dart.coverageReportOf('.', options: options),
        isA<DartCoverageReport>(),
      );
    });
  });

  group(TestReporter, () {
    test('parses its CLI name, and defaults to compact', () {
      expect(TestReporter.parse('failures-only'), TestReporter.failuresOnly);
      expect(TestReporter.parse('compact'), TestReporter.compact);
      expect(TestReporter.parse(null), TestReporter.compact);
    });

    test('redraws a live line only when it shows progress', () {
      expect(TestReporter.compact.showsProgress, isTrue);
      expect(TestReporter.compact.failureLineEnd, isEmpty);

      expect(TestReporter.failuresOnly.showsProgress, isFalse);
      expect(TestReporter.failuresOnly.failureLineEnd, equals('\n'));
    });
  });

  group(TestCLIRunner, () {
    setUpAll(() {
      registerFallbackValue(_FakeGeneratorTarget());
      registerFallbackValue(FileConflictResolution.prompt);
    });

    group('.validateTarget', () {
      late Logger logger;
      late Directory targetDirectory;

      setUp(() {
        logger = _MockLogger();
        targetDirectory = Directory.systemTemp.createTempSync(
          'validate_target_',
        );
        addTearDown(() => targetDirectory.deleteSync(recursive: true));
      });

      int? validateTarget({
        bool recursive = false,
        bool workspace = false,
        List<String> rest = const [],
        String packageConcurrency = '1',
        Set<String> ignore = const {},
      }) => TestCLIRunner.validateTarget(
        targetPath: targetDirectory.path,
        recursive: recursive,
        workspace: workspace,
        ignore: ignore,
        rest: rest,
        rawPackageConcurrency: packageConcurrency,
        testType: TestRunType.dart,
        logger: logger,
      );

      test('lets the tests of a package run', () {
        File(p.join(targetDirectory.path, 'pubspec.yaml')).createSync();

        expect(validateTarget(), isNull);
        verifyNever(() => logger.err(any()));
      });

      test('rejects --ignore without --recursive or --workspace', () {
        File(p.join(targetDirectory.path, 'pubspec.yaml')).createSync();

        expect(validateTarget(ignore: {'a'}), equals(ExitCode.usage.code));
        verify(() => logger.err('--ignore needs --recursive or --workspace.'))
            .called(1);
      });

      test('lets a recursive run go without a pubspec', () {
        expect(validateTarget(recursive: true), isNull);
        verifyNever(() => logger.err(any()));
      });

      test('rejects a package concurrency that is not a positive integer', () {
        for (final value in ['0', '-1', 'many']) {
          expect(
            validateTarget(packageConcurrency: value),
            equals(ExitCode.usage.code),
          );
        }
        verify(
          () => logger.err('--package-concurrency must be a positive integer.'),
        ).called(3);
      });

      test('rejects test targets together with --recursive', () {
        expect(
          validateTarget(recursive: true, rest: ['test/a_test.dart']),
          equals(ExitCode.usage.code),
        );
        verify(
          () => logger.err(
            any(
              that: contains(
                'Cannot target specific test files together with --recursive.',
              ),
            ),
          ),
        ).called(1);
      });

      test('rejects test targets together with --workspace', () {
        File(p.join(targetDirectory.path, 'pubspec.yaml')).createSync();

        expect(
          validateTarget(workspace: true, rest: ['test/a_test.dart']),
          equals(ExitCode.usage.code),
        );
        verify(
          () => logger.err(
            any(
              that: contains(
                'Cannot target specific test files together with --workspace.',
              ),
            ),
          ),
        ).called(1);
      });

      test('lets a workspace run go with option arguments', () {
        File(p.join(targetDirectory.path, 'pubspec.yaml')).createSync();

        expect(validateTarget(workspace: true, rest: ['--fail-fast']), isNull);
        verifyNever(() => logger.err(any()));
      });

      test('rejects --recursive together with --workspace', () {
        expect(
          validateTarget(recursive: true, workspace: true),
          equals(ExitCode.usage.code),
        );
        verify(() => logger.err('Cannot combine --recursive with --workspace.'))
            .called(1);
      });

      test('rejects a directory without a pubspec', () {
        expect(validateTarget(), equals(ExitCode.noInput.code));
        verify(
          () => logger.err(
            any(
              that: contains(
                'This command should be run from the root of your Dart '
                'project.',
              ),
            ),
          ),
        ).called(1);
      });
    });

    group('.exitCodeOf', () {
      late Logger logger;

      setUp(() => logger = _MockLogger());

      test('succeeds when every test process succeeds', () async {
        await expectLater(
          TestCLIRunner.exitCodeOf(
            () async => [ExitCode.success.code, ExitCode.success.code],
            logger: logger,
          ),
          completion(equals(ExitCode.success.code)),
        );
      });

      test('fails when a test process fails', () async {
        await expectLater(
          TestCLIRunner.exitCodeOf(
            () async => [ExitCode.success.code, ExitCode.unavailable.code],
            logger: logger,
          ),
          completion(equals(ExitCode.software.code)),
        );
      });

      test('reports an unmet coverage threshold', () async {
        await expectLater(
          TestCLIRunner.exitCodeOf(
            () => throw const MinCoverageNotMet(50, minCoverage: 80),
            logger: logger,
          ),
          completion(equals(ExitCode.software.code)),
        );
        verify(
          () => logger.err('Expected coverage >= 80.00% but actual is 50.00%.'),
        ).called(1);
      });

      test('reports an --ignore that leaves out every package', () async {
        await expectLater(
          TestCLIRunner.exitCodeOf(
            () => throw AllPackagesIgnored(),
            logger: logger,
          ),
          completion(equals(ExitCode.usage.code)),
        );
        verify(() => logger.err('--ignore leaves out every package.'))
            .called(1);
      });

      test('lists the uncovered lines only when asked to', () async {
        for (final showUncovered in [false, true]) {
          await TestCLIRunner.exitCodeOf(
            () => throw MinCoverageNotMet(
              50,
              minCoverage: 80,
              uncoveredLines: const {
                'lib/a.dart': [2],
              },
              showUncovered: showUncovered,
            ),
            logger: logger,
          );
        }

        verify(() => logger.err('Lines not covered:\n\t- lib/a.dart: 2'))
            .called(1);
      });

      test('records an unmet coverage threshold', () async {
        const exception = MinCoverageNotMet(50, minCoverage: 80);
        final recorder = TestRunRecorder();

        await TestRunRecorder.runZoned(
          () => TestCLIRunner.exitCodeOf(() => throw exception, logger: logger),
          recorder: recorder,
        );

        expect(recorder.coverageNotMet, same(exception));
        expect(recorder.testsFailed, isFalse);
      });

      test('reports an invalid optimization glob as a config error', () async {
        const exception = InvalidOptimizationGlob('bad glob');

        await expectLater(
          TestCLIRunner.exitCodeOf(() => throw exception, logger: logger),
          completion(equals(ExitCode.config.code)),
        );
        verify(() => logger.err('$exception')).called(1);
      });

      test('reports a missing coverage report as unavailable', () async {
        const exception = CoverageReportMissing('/package');

        await expectLater(
          TestCLIRunner.exitCodeOf(() => throw exception, logger: logger),
          completion(equals(ExitCode.unavailable.code)),
        );
        verify(() => logger.err('$exception')).called(1);
      });

      test('reports any other exception as unavailable', () async {
        await expectLater(
          TestCLIRunner.exitCodeOf(
            () => throw Exception('oops'),
            logger: logger,
          ),
          completion(equals(ExitCode.unavailable.code)),
        );
        verify(() => logger.err('Exception: oops')).called(1);
      });
    });

    group('.test', () {
      late Progress progress;
      late Logger logger;
      late GeneratorHooks hooks;
      late MasonGenerator generator;
      late List<String> stdoutLogs;
      late List<String> stderrLogs;
      late List<String> testRunnerArgs;

      VeryGoodTestRunner testRunner(
        Stream<TestEvent> stream, {
        void Function()? onStart,
      }) {
        return ({
          arguments,
          environment,
          runInShell = false,
          workingDirectory,
        }) {
          onStart?.call();
          if (arguments != null) testRunnerArgs.addAll(arguments);
          return stream;
        };
      }

      void writeDartCoverage(String packageRoot) =>
          File(p.join(packageRoot, 'coverage', 'test', 'a_test.dart.vm.json'))
            ..createSync(recursive: true)
            ..writeAsStringSync('{"coverage":[]}');

      GeneratorBuilder generatorBuilder() {
        return (bundle) async => generator;
      }

      setUp(() {
        logger = _MockLogger();
        progress = _MockProgress();
        hooks = _MockGeneratorHooks();
        generator = _MockMasonGenerator();

        when(() => logger.progress(any())).thenReturn(progress);
        when(() => generator.hooks).thenReturn(hooks);
        when(
          () => hooks.preGen(
            vars: any(named: 'vars'),
            onVarsChanged: any(named: 'onVarsChanged'),
            workingDirectory: any(named: 'workingDirectory'),
          ),
        ).thenAnswer((_) async {});
        when(
          () => generator.generate(
            any(),
            vars: any(named: 'vars'),
            fileConflictResolution: any(named: 'fileConflictResolution'),
          ),
        ).thenAnswer((_) async => []);

        testRunnerArgs = [];
        stdoutLogs = [];
        stderrLogs = [];
      });

      final testRunners = [
        (name: 'flutter', runner: Flutter.test),
        (name: 'dart', runner: Dart.test),
      ];

      for (final testRunnerType in testRunners) {
        final name = testRunnerType.name;
        final testRunner = testRunnerType.runner;

        group('when the runner type is $name', () {
          test(
            'cleanup the .test_optimizer file when SIGINT is emitted',
            () async {
              final streamController = StreamController<ProcessSignal>();
              await ProcessSignalOverrides.runZoned(() async {
                final tempDirectory = Directory.systemTemp.createTempSync();
                addTearDown(() => tempDirectory.deleteSync(recursive: true));

                final updatedVars = <String, dynamic>{
                  'package-root': tempDirectory.path,
                  'foo': 'bar',
                };

                File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
                Directory(p.join(tempDirectory.path, 'test')).createSync();
                when(
                  () => hooks.preGen(
                    vars: any(named: 'vars'),
                    onVarsChanged: any(named: 'onVarsChanged'),
                    workingDirectory: any(named: 'workingDirectory'),
                  ),
                ).thenAnswer((invocation) async {
                  (invocation.namedArguments[#onVarsChanged]
                          as void Function(Map<String, dynamic> vars))
                      .call(updatedVars);
                });
                ProcessSignalOverrides.current?.addSIGINT();
                await testRunner(
                  cwd: tempDirectory.path,
                  logger: logger,
                  stdout: stdoutLogs.add,
                  stderr: stderrLogs.add,
                  buildGenerator: generatorBuilder(),
                  optimizePerformance: true,
                );
                final filePath = p.join(
                  tempDirectory.path,
                  'test',
                  '.test_optimizer.dart',
                );
                final testOptimizerFile = File(filePath);
                expect(testOptimizerFile.existsSync(), isFalse);
              }, sigintStream: streamController.stream);
            },
          );

          test('throws when pubspec not found', () async {
            await expectLater(
              () =>
                  Flutter.test(logger: logger, cwd: Directory.systemTemp.path),
              throwsA(isA<PubspecNotFound>()),
            );
          });

          test('completes when there is no test directory', () async {
            final tempDirectory = Directory.systemTemp.createTempSync();
            addTearDown(() => tempDirectory.deleteSync(recursive: true));

            File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
            await expectLater(
              Flutter.test(
                cwd: tempDirectory.path,
                stdout: stdoutLogs.add,
                stderr: stderrLogs.add,
                logger: logger,
              ),
              completion(equals([ExitCode.success.code])),
            );
            expect(
              stdoutLogs,
              equals([
                'Running "flutter test" in . ...\n',
                'No test folder found in .\n',
              ]),
            );
          });
        });
      }

      group('workspace', () {
        late Directory rootDirectory;
        late List<String> startedPackages;

        Directory createPackage(String name) {
          final directory = Directory(p.join(rootDirectory.path, name))
            ..createSync(recursive: true);
          File(p.join(directory.path, 'pubspec.yaml')).createSync();
          Directory(p.join(directory.path, 'test')).createSync();
          return directory;
        }

        Stream<TestEvent> runner({
          List<String>? arguments,
          String? workingDirectory,
          Map<String, String>? environment,
          bool runInShell = false,
        }) {
          if (workingDirectory != null) startedPackages.add(workingDirectory);
          return Stream.fromIterable([
            const DoneTestEvent(success: true, time: 0),
            const ExitTestEvent(exitCode: 0, time: 0),
          ]);
        }

        setUp(() {
          rootDirectory = Directory.systemTemp.createTempSync();
          addTearDown(() => rootDirectory.deleteSync(recursive: true));
          startedPackages = [];
        });

        test('shares compiled tests through the workspace root', () async {
          final workspaceRoot = createPackage('app');
          final member = createPackage(p.join('app', 'packages', 'member'));

          Stream<TestEvent> compilingRunner({
            List<String>? arguments,
            String? workingDirectory,
            Map<String, String>? environment,
            bool runInShell = false,
          }) {
            File(
              p.join(
                workingDirectory!,
                '.dart_tool',
                'test',
                'incremental_kernel.a',
              ),
            ).createSync(recursive: true);
            return runner(workingDirectory: workingDirectory);
          }

          await ProcessOverrides.runZoned(
            () => TestCLIRunner.test(
              cwd: member.path,
              workspace: true,
              logger: logger,
              testType: TestRunType.dart,
              overrideTestRunner: compilingRunner,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
            ),
            runProcess:
                (
                  executable,
                  arguments, {
                  workingDirectory,
                  runInShell = false,
                }) async => executable == 'cp'
                // The store clones its files with cp on macOS.
                ? await Process.run(executable, arguments)
                : ProcessResult(
                    42,
                    ExitCode.success.code,
                    jsonEncode({
                      'packages': [
                        {'name': 'member', 'path': member.path},
                        {'name': 'app', 'path': workspaceRoot.path},
                      ],
                    }),
                    '',
                  ),
          );

          final store = p.join('.dart_tool', 'very_good_cli', 'test_cache');
          expect(
            File(
              p.join(workspaceRoot.path, store, 'dart', 'incremental_kernel.a'),
            ).existsSync(),
            isTrue,
          );
          expect(Directory(p.join(member.path, store)).existsSync(), isFalse);
        });

        test('runs the tests of the workspace packages only', () async {
          final workspaceRoot = createPackage('app');
          final member = createPackage(p.join('app', 'packages', 'member'));
          createPackage(p.join('app', '.worktrees', 'feature'));

          final commands = <List<String>>[];
          final directories = <String?>[];
          final results = await ProcessOverrides.runZoned(
            () => TestCLIRunner.test(
              cwd: workspaceRoot.path,
              workspace: true,
              logger: logger,
              testType: TestRunType.dart,
              overrideTestRunner: runner,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
            ),
            runProcess:
                (
                  executable,
                  arguments, {
                  workingDirectory,
                  runInShell = false,
                }) async {
                  commands.add([executable, ...arguments]);
                  directories.add(workingDirectory);
                  return ProcessResult(
                    42,
                    ExitCode.success.code,
                    jsonEncode({
                      'packages': [
                        {'name': 'app', 'path': workspaceRoot.path},
                        {'name': 'member', 'path': member.path},
                      ],
                    }),
                    '',
                  );
                },
          );

          expect(
            results,
            equals([ExitCode.success.code, ExitCode.success.code]),
          );
          expect(
            commands,
            equals([
              ['dart', 'pub', 'workspace', 'list', '--json'],
            ]),
          );
          expect(directories, equals([workspaceRoot.path]));
          expect(
            startedPackages.map(p.normalize),
            equals([p.normalize(workspaceRoot.path), p.normalize(member.path)]),
          );
        });

        test('runs at most --package-concurrency packages at a time', () async {
          final first = createPackage('first');
          final second = createPackage('second');
          final third = createPackage('third');
          final releases = <String, Completer<void>>{
            for (final dir in [first, second, third])
              p.normalize(dir.path): Completer<void>(),
          };

          Stream<TestEvent> blockingRunner({
            List<String>? arguments,
            String? workingDirectory,
            Map<String, String>? environment,
            bool runInShell = false,
          }) async* {
            startedPackages.add(workingDirectory!);
            await releases[p.normalize(workingDirectory)]!.future;
            yield MessageTestEvent(
              message: 'EXCEPTION in ${p.basename(workingDirectory)}',
              testID: 1,
              messageType: 'print',
              time: 0,
            );
            yield const DoneTestEvent(success: true, time: 0);
            yield const ExitTestEvent(exitCode: 0, time: 0);
          }

          final run = ProcessOverrides.runZoned(
            () => TestCLIRunner.test(
              cwd: first.path,
              workspace: true,
              packageConcurrency: 2,
              logger: logger,
              testType: TestRunType.dart,
              overrideTestRunner: blockingRunner,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
            ),
            runProcess:
                (
                  executable,
                  arguments, {
                  workingDirectory,
                  runInShell = false,
                }) async => ProcessResult(
                  42,
                  ExitCode.success.code,
                  jsonEncode({
                    'packages': [
                      for (final dir in [first, second, third])
                        {'name': p.basename(dir.path), 'path': dir.path},
                    ],
                  }),
                  '',
                ),
          );

          // Two packages run at the same time, the third waits for one.
          await Future<void>.delayed(const Duration(milliseconds: 100));
          expect(startedPackages, hasLength(2));

          releases[p.normalize(second.path)]!.complete();
          await Future<void>.delayed(const Duration(milliseconds: 100));
          expect(startedPackages, hasLength(3));
          releases[p.normalize(third.path)]!.complete();
          releases[p.normalize(first.path)]!.complete();

          final results = await run;
          expect(results, equals(List.filled(3, ExitCode.success.code)));

          final running = stdoutLogs
              .where((line) => line.startsWith('Running'))
              .toList();
          expect(running, hasLength(3));
          expect(running[0], contains('in . ...'));
          expect(running[1], contains('second'));
          expect(running[2], contains('third'));
          expect(
            stderrLogs.map((line) => line.split(' ').last),
            equals(['first', 'second', 'third']),
          );
        });

        group('with packages running at the same time', () {
          late Map<String, List<Completer<void>>> gates;

          Future<List<int>> runWorkspace(
            List<Directory> packages, {
            required int concurrency,
          }) {
            Stream<TestEvent> gatedRunner({
              List<String>? arguments,
              String? workingDirectory,
              Map<String, String>? environment,
              bool runInShell = false,
            }) async* {
              final name = p.basename(workingDirectory!);
              for (final (step, gate) in gates[name]!.indexed) {
                await gate.future;
                yield MessageTestEvent(
                  message: 'EXCEPTION $name $step',
                  testID: 1,
                  messageType: 'print',
                  time: 0,
                );
              }
              yield const DoneTestEvent(success: true, time: 0);
              yield const ExitTestEvent(exitCode: 0, time: 0);
            }

            return ProcessOverrides.runZoned(
              () => TestCLIRunner.test(
                cwd: packages.first.path,
                workspace: true,
                packageConcurrency: concurrency,
                logger: logger,
                testType: TestRunType.dart,
                overrideTestRunner: gatedRunner,
                stdout: stdoutLogs.add,
                stderr: stderrLogs.add,
              ),
              runProcess:
                  (
                    executable,
                    arguments, {
                    workingDirectory,
                    runInShell = false,
                  }) async => ProcessResult(
                    42,
                    ExitCode.success.code,
                    jsonEncode({
                      'packages': [
                        for (final dir in packages)
                          {'name': p.basename(dir.path), 'path': dir.path},
                      ],
                    }),
                    '',
                  ),
            );
          }

          Future<void> open(String name, [int step = 0]) async {
            gates[name]![step].complete();
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }

          List<String> printed() => [
            for (final line in stderrLogs) line.split('EXCEPTION ').last,
          ];

          test('prints the packages that finish while another one streams '
              'once it is done, in the order they finished', () async {
            final packages = [
              for (final name in ['a', 'b', 'c']) createPackage(name),
            ];
            gates = {
              for (final name in ['a', 'b', 'c']) name: [Completer<void>()],
            };

            final run = runWorkspace(packages, concurrency: 3);
            await Future<void>.delayed(const Duration(milliseconds: 100));

            await open('c');
            await open('b');
            expect(printed(), isEmpty);

            await open('a');
            expect(printed(), equals(['a 0', 'c 0', 'b 0']));
            expect(await run, equals(List.filled(3, ExitCode.success.code)));
          });

          test('streams the running package that started first once the '
              'streaming one is done', () async {
            final packages = [
              for (final name in ['a', 'b', 'c']) createPackage(name),
            ];
            gates = {
              'a': [Completer<void>()],
              'b': [Completer<void>(), Completer<void>()],
              'c': [Completer<void>()],
            };

            final run = runWorkspace(packages, concurrency: 2);
            await Future<void>.delayed(const Duration(milliseconds: 100));

            await open('b');
            expect(printed(), isEmpty);

            await open('a');
            expect(printed(), equals(['a 0', 'b 0']));

            await open('c');
            expect(printed(), equals(['a 0', 'b 0']));

            await open('b', 1);
            expect(printed(), equals(['a 0', 'b 0', 'b 1', 'c 0']));
            expect(await run, equals(List.filled(3, ExitCode.success.code)));
          });
        });

        test('runs the packages of --recursive concurrently', () async {
          final first = createPackage('first');
          createPackage('second');
          final release = Completer<void>();

          Stream<TestEvent> blockingRunner({
            List<String>? arguments,
            String? workingDirectory,
            Map<String, String>? environment,
            bool runInShell = false,
          }) async* {
            startedPackages.add(workingDirectory!);
            await release.future;
            yield const DoneTestEvent(success: true, time: 0);
            yield const ExitTestEvent(exitCode: 0, time: 0);
          }

          final run = TestCLIRunner.test(
            cwd: rootDirectory.path,
            recursive: true,
            packageConcurrency: 2,
            logger: logger,
            testType: TestRunType.dart,
            overrideTestRunner: blockingRunner,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
          );

          await Future<void>.delayed(const Duration(milliseconds: 100));
          expect(startedPackages, hasLength(2));
          expect(startedPackages, contains(p.normalize(first.path)));

          release.complete();
          expect(await run, equals(List.filled(2, ExitCode.success.code)));
        });

        test('starts the packages with the most test files first when they run '
            'concurrently', () async {
          Directory packageWithTests(String name, int count) {
            final directory = createPackage(name);
            for (var i = 0; i < count; i++) {
              File(p.join(directory.path, 'test', 'src', '${i}_test.dart'))
                  .createSync(recursive: true);
            }
            return directory;
          }

          final small = packageWithTests('small', 1);
          final untested = createPackage('untested');
          Directory(p.join(untested.path, 'test')).deleteSync();
          final large = packageWithTests('large', 3);
          final medium = packageWithTests('medium', 2);
          final packages = [small, untested, large, medium];
          final releases = {
            for (final dir in packages)
              p.normalize(dir.path): Completer<void>(),
          };

          Stream<TestEvent> blockingRunner({
            List<String>? arguments,
            String? workingDirectory,
            Map<String, String>? environment,
            bool runInShell = false,
          }) async* {
            startedPackages.add(p.normalize(workingDirectory!));
            await releases[p.normalize(workingDirectory)]!.future;
            yield const DoneTestEvent(success: true, time: 0);
            yield const ExitTestEvent(exitCode: 0, time: 0);
          }

          final run = ProcessOverrides.runZoned(
            () => TestCLIRunner.test(
              cwd: small.path,
              workspace: true,
              packageConcurrency: 2,
              logger: logger,
              testType: TestRunType.dart,
              overrideTestRunner: blockingRunner,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
            ),
            runProcess:
                (
                  executable,
                  arguments, {
                  workingDirectory,
                  runInShell = false,
                }) async => ProcessResult(
                  42,
                  ExitCode.success.code,
                  jsonEncode({
                    'packages': [
                      for (final dir in packages)
                        {'name': p.basename(dir.path), 'path': dir.path},
                    ],
                  }),
                  '',
                ),
          );

          Future<void> release(Directory package) async {
            releases[p.normalize(package.path)]!.complete();
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }

          await Future<void>.delayed(const Duration(milliseconds: 100));
          expect(
            startedPackages,
            unorderedEquals([
              p.normalize(large.path),
              p.normalize(medium.path),
            ]),
          );
          expect(
            stdoutLogs.where((line) => line.startsWith('Running')),
            equals([
              'Running "dart test" in ${p.join('.', '..', 'large')} ...\n',
            ]),
          );
          await release(large);
          expect(startedPackages.last, equals(p.normalize(small.path)));
          await release(medium);
          await release(small);
          // Without a test directory, a package doesn't reach the runner.
          expect(startedPackages, hasLength(3));

          await run;
          expect(
            stdoutLogs.where((line) => line.startsWith('Running')),
            equals([
              for (final name in ['large', 'medium'])
                'Running "dart test" in ${p.join('.', '..', name)} ...\n',
              'Running "dart test" in . ...\n',
              'Running "dart test" in ${p.join('.', '..', 'untested')} ...\n',
            ]),
          );
        });

        test(
          'starts the packages in order when they run one at a time',
          () async {
            final small = createPackage('small');
            final large = createPackage('large');
            File(p.join(large.path, 'test', 'large_test.dart')).createSync();

            await ProcessOverrides.runZoned(
              () => TestCLIRunner.test(
                cwd: small.path,
                workspace: true,
                logger: logger,
                testType: TestRunType.dart,
                overrideTestRunner: runner,
                stdout: stdoutLogs.add,
                stderr: stderrLogs.add,
              ),
              runProcess:
                  (
                    executable,
                    arguments, {
                    workingDirectory,
                    runInShell = false,
                  }) async => ProcessResult(
                    42,
                    ExitCode.success.code,
                    jsonEncode({
                      'packages': [
                        for (final dir in [small, large])
                          {'name': p.basename(dir.path), 'path': dir.path},
                      ],
                    }),
                    '',
                  ),
            );

            expect(
              startedPackages.map(p.normalize),
              equals([p.normalize(small.path), p.normalize(large.path)]),
            );
          },
        );

        test('runs a package whose tests cannot be listed', () async {
          final packages = [createPackage('first'), createPackage('second')];
          final locked = Directory(p.join(packages.last.path, 'test', 'locked'))
            ..createSync();
          Process.runSync('chmod', ['000', locked.path]);
          addTearDown(() => Process.runSync('chmod', ['755', locked.path]));

          final results = await ProcessOverrides.runZoned(
            () => TestCLIRunner.test(
              cwd: packages.first.path,
              workspace: true,
              packageConcurrency: 2,
              logger: logger,
              testType: TestRunType.dart,
              overrideTestRunner: runner,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
            ),
            runProcess:
                (
                  executable,
                  arguments, {
                  workingDirectory,
                  runInShell = false,
                }) async => ProcessResult(
                  42,
                  ExitCode.success.code,
                  jsonEncode({
                    'packages': [
                      for (final dir in packages)
                        {'name': p.basename(dir.path), 'path': dir.path},
                    ],
                  }),
                  '',
                ),
          );

          expect(results, equals(List.filled(2, ExitCode.success.code)));
        }, skip: Platform.isWindows);

        test('stops starting packages once one fails', () async {
          createPackage('first');
          createPackage('second');
          createPackage('third');
          var generated = 0;
          when(
            () => hooks.preGen(
              vars: any(named: 'vars'),
              onVarsChanged: any(named: 'onVarsChanged'),
              workingDirectory: any(named: 'workingDirectory'),
            ),
          ).thenAnswer((_) async {
            if (generated++ == 0) throw Exception('oops');
          });

          await expectLater(
            TestCLIRunner.test(
              cwd: rootDirectory.path,
              recursive: true,
              packageConcurrency: 2,
              logger: logger,
              testType: TestRunType.dart,
              optimizer: TestOptimizer(
                enabled: true,
                buildGenerator: generatorBuilder(),
              ),
              overrideTestRunner: runner,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
            ),
            throwsException,
          );
          // The package that was already running finishes, the last one
          // never starts.
          expect(startedPackages, hasLength(1));
        });

        test(
          'keeps the optimizer quiet when packages run concurrently',
          () async {
            createPackage('first');
            createPackage('second');

            await TestCLIRunner.test(
              cwd: rootDirectory.path,
              recursive: true,
              packageConcurrency: 2,
              logger: logger,
              testType: TestRunType.dart,
              optimizer: TestOptimizer(
                enabled: true,
                buildGenerator: generatorBuilder(),
              ),
              overrideTestRunner: runner,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
            );

            expect(startedPackages, hasLength(2));
            verifyNever(() => logger.progress(any()));
          },
        );

        test('shows the packages relative to a working directory that moves '
            'while the optimizer runs', () async {
          final first = createPackage('first');
          final second = createPackage('second');
          final original = Directory.current;
          addTearDown(() => Directory.current = original);
          when(
            () => hooks.preGen(
              vars: any(named: 'vars'),
              onVarsChanged: any(named: 'onVarsChanged'),
              workingDirectory: any(named: 'workingDirectory'),
            ),
          ).thenAnswer((_) async => Directory.current = second.path);

          await ProcessOverrides.runZoned(
            () => TestCLIRunner.test(
              cwd: p.relative(first.path),
              workspace: true,
              packageConcurrency: 2,
              logger: logger,
              testType: TestRunType.dart,
              optimizer: TestOptimizer(
                enabled: true,
                buildGenerator: generatorBuilder(),
              ),
              overrideTestRunner: runner,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
            ),
            runProcess:
                (
                  executable,
                  arguments, {
                  workingDirectory,
                  runInShell = false,
                }) async => ProcessResult(
                  42,
                  ExitCode.success.code,
                  jsonEncode({
                    'packages': [
                      {'name': 'first', 'path': p.relative(first.path)},
                      {'name': 'second', 'path': p.relative(second.path)},
                    ],
                  }),
                  '',
                ),
          );

          expect(
            stdoutLogs.where((line) => line.startsWith('Running')),
            equals([
              'Running "dart test" in . ...\n',
              'Running "dart test" in ${p.join('.', '..', 'second')} ...\n',
            ]),
          );
        });

        test(
          'keeps the optimizer progress when only one package runs',
          () async {
            createPackage('first');

            await TestCLIRunner.test(
              cwd: rootDirectory.path,
              recursive: true,
              packageConcurrency: 2,
              logger: logger,
              testType: TestRunType.dart,
              optimizer: TestOptimizer(
                enabled: true,
                buildGenerator: generatorBuilder(),
              ),
              overrideTestRunner: runner,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
            );

            verify(() => logger.progress('Optimizing tests')).called(1);
          },
        );

        test('leaves out the ignored workspace packages', () async {
          final workspaceRoot = createPackage('app');
          final members = [
            for (final name in ['first', 'second', 'third', 'third/example'])
              createPackage(p.join('app', 'packages', name)),
          ];

          final results = await ProcessOverrides.runZoned(
            () => TestCLIRunner.test(
              cwd: workspaceRoot.path,
              workspace: true,
              ignore: {'second', 'packages/th*'},
              logger: logger,
              testType: TestRunType.dart,
              overrideTestRunner: runner,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
            ),
            runProcess:
                (
                  executable,
                  arguments, {
                  workingDirectory,
                  runInShell = false,
                }) async => ProcessResult(
                  42,
                  ExitCode.success.code,
                  jsonEncode({
                    'packages': [
                      {'name': 'app', 'path': workspaceRoot.path},
                      for (final member in members)
                        {'name': p.basename(member.path), 'path': member.path},
                    ],
                  }),
                  '',
                ),
          );

          expect(
            results,
            equals([ExitCode.success.code, ExitCode.success.code]),
          );
          expect(
            startedPackages.map(p.normalize),
            equals([
              p.normalize(workspaceRoot.path),
              p.normalize(members.first.path),
            ]),
          );
        });

        test(
          'matches --ignore against the package directory with --recursive',
          () async {
            final packages = [
              for (final name in ['first', 'second', 'third', 'third/example'])
                createPackage(p.join('packages', name)),
            ];

            await TestCLIRunner.test(
              cwd: rootDirectory.path,
              recursive: true,
              ignore: {'second', 'packages/th*'},
              logger: logger,
              testType: TestRunType.dart,
              overrideTestRunner: runner,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
            );

            expect(
              startedPackages.map(p.normalize),
              equals([p.normalize(packages.first.path)]),
            );
          },
        );

        test('runs the packages of a project that lives in a build '
            'directory with --recursive', () async {
          final package = createPackage(p.join('build', 'project', 'first'));

          await TestCLIRunner.test(
            cwd: p.join(rootDirectory.path, 'build', 'project'),
            recursive: true,
            logger: logger,
            testType: TestRunType.dart,
            overrideTestRunner: runner,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
          );

          expect(
            startedPackages.map(p.normalize),
            equals([p.normalize(package.path)]),
          );
        });

        test(
          'fails when --ignore leaves out every workspace package',
          () async {
            final workspaceRoot = createPackage('app');

            await expectLater(
              ProcessOverrides.runZoned(
                () => TestCLIRunner.test(
                  cwd: workspaceRoot.path,
                  workspace: true,
                  ignore: {'*'},
                  logger: logger,
                  testType: TestRunType.dart,
                  overrideTestRunner: runner,
                ),
                runProcess:
                    (
                      executable,
                      arguments, {
                      workingDirectory,
                      runInShell = false,
                    }) async => ProcessResult(
                      42,
                      ExitCode.success.code,
                      jsonEncode({
                        'packages': [
                          {'name': 'app', 'path': workspaceRoot.path},
                        ],
                      }),
                      '',
                    ),
              ),
              throwsA(isA<AllPackagesIgnored>()),
            );
            expect(startedPackages, isEmpty);
          },
        );

        test(
          'fails when --ignore leaves out every package with --recursive',
          () async {
            createPackage(p.join('packages', 'first'));

            await expectLater(
              TestCLIRunner.test(
                cwd: rootDirectory.path,
                recursive: true,
                ignore: {'packages'},
                logger: logger,
                testType: TestRunType.dart,
                overrideTestRunner: runner,
              ),
              throwsA(isA<AllPackagesIgnored>()),
            );
            expect(startedPackages, isEmpty);
          },
        );

        test('fails when the workspace packages cannot be listed', () async {
          final workspaceRoot = createPackage('app');

          await expectLater(
            ProcessOverrides.runZoned(
              () => TestCLIRunner.test(
                cwd: workspaceRoot.path,
                workspace: true,
                logger: logger,
                testType: TestRunType.dart,
                overrideTestRunner: runner,
              ),
              runProcess:
                  (
                    executable,
                    arguments, {
                    workingDirectory,
                    runInShell = false,
                  }) async => ProcessResult(
                    42,
                    ExitCode.usage.code,
                    '',
                    'Could not find a subcommand named "workspace".',
                  ),
            ),
            throwsA(isA<ProcessException>()),
          );
          expect(startedPackages, isEmpty);
        });
      });

      group('recursive with SIGINT', () {
        test('short-circuits the remaining packages when SIGINT is emitted '
            'during the first package', () async {
          final streamController = StreamController<ProcessSignal>();
          await ProcessSignalOverrides.runZoned(() async {
            final rootDirectory = Directory.systemTemp.createTempSync();
            addTearDown(() => rootDirectory.deleteSync(recursive: true));

            for (final name in ['package_a', 'package_b']) {
              final pkgDir = Directory(p.join(rootDirectory.path, name))
                ..createSync();
              File(p.join(pkgDir.path, 'pubspec.yaml')).createSync();
              Directory(p.join(pkgDir.path, 'test')).createSync();
            }

            final startedPackages = <String>[];
            Stream<TestEvent> runner({
              List<String>? arguments,
              String? workingDirectory,
              Map<String, String>? environment,
              bool runInShell = false,
            }) {
              if (workingDirectory != null) {
                startedPackages.add(workingDirectory);
              }
              Timer.run(() {
                ProcessSignalOverrides.current?.addSIGINT();
              });
              return StreamController<TestEvent>().stream;
            }

            final results = await TestCLIRunner.test(
              cwd: rootDirectory.path,
              recursive: true,
              logger: logger,
              testType: TestRunType.flutter,
              overrideTestRunner: runner,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
            );

            expect(results, equals([ExitCode.success.code]));
            expect(
              startedPackages,
              hasLength(1),
              reason:
                  'the second package must not be started once SIGINT has '
                  'been emitted',
            );
          }, sigintStream: streamController.stream);
        });

        test(
          'does not throw when subscribing to sigintWatch across packages',
          () async {
            final streamController = StreamController<ProcessSignal>();
            await ProcessSignalOverrides.runZoned(() async {
              final rootDirectory = Directory.systemTemp.createTempSync();
              addTearDown(() => rootDirectory.deleteSync(recursive: true));

              for (final name in ['package_a', 'package_b']) {
                final pkgDir = Directory(p.join(rootDirectory.path, name))
                  ..createSync();
                File(p.join(pkgDir.path, 'pubspec.yaml')).createSync();
                Directory(p.join(pkgDir.path, 'test')).createSync();
              }

              Stream<TestEvent> runner({
                List<String>? arguments,
                String? workingDirectory,
                Map<String, String>? environment,
                bool runInShell = false,
              }) {
                return Stream.fromIterable([
                  const DoneTestEvent(success: true, time: 0),
                  const ExitTestEvent(exitCode: 0, time: 0),
                ]);
              }

              await expectLater(
                TestCLIRunner.test(
                  cwd: rootDirectory.path,
                  recursive: true,
                  logger: logger,
                  testType: TestRunType.flutter,
                  overrideTestRunner: runner,
                  stdout: stdoutLogs.add,
                  stderr: stderrLogs.add,
                ),
                completion(
                  equals([ExitCode.success.code, ExitCode.success.code]),
                ),
              );
            }, sigintStream: streamController.stream);
          },
        );

        test('does not spawn the test runner when SIGINT fires before '
            '_testCommand subscribes', () async {
          final streamController = StreamController<ProcessSignal>();
          await ProcessSignalOverrides.runZoned(() async {
            final tempDirectory = Directory.systemTemp.createTempSync();
            addTearDown(() => tempDirectory.deleteSync(recursive: true));

            File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
            Directory(p.join(tempDirectory.path, 'test')).createSync();
            when(
              () => hooks.preGen(
                vars: any(named: 'vars'),
                onVarsChanged: any(named: 'onVarsChanged'),
                workingDirectory: any(named: 'workingDirectory'),
              ),
            ).thenAnswer((invocation) async {
              ProcessSignalOverrides.current?.addSIGINT();
              (invocation.namedArguments[#onVarsChanged]
                      as void Function(Map<String, dynamic> vars))
                  .call(<String, dynamic>{
                    'package-root': tempDirectory.path,
                    'tests': [
                      {'path': 'a_test.dart', 'identifier': 'a'},
                    ],
                  });
            });

            var runnerCalled = false;
            Stream<TestEvent> runner({
              List<String>? arguments,
              String? workingDirectory,
              Map<String, String>? environment,
              bool runInShell = false,
            }) {
              runnerCalled = true;
              return StreamController<TestEvent>().stream;
            }

            await expectLater(
              TestCLIRunner.test(
                testType: TestRunType.flutter,
                cwd: tempDirectory.path,
                logger: logger,
                stdout: stdoutLogs.add,
                stderr: stderrLogs.add,
                optimizer: TestOptimizer(
                  enabled: true,
                  buildGenerator: generatorBuilder(),
                ),
                overrideTestRunner: runner,
              ),
              completion(equals([ExitCode.success.code])),
            );

            expect(
              runnerCalled,
              isFalse,
              reason:
                  '_testCommand must not spawn the test runner when SIGINT '
                  'was already emitted before its subscription',
            );
          }, sigintStream: streamController.stream);
        });
      });

      test('runs tests and shows timer until tests start', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        final controller = StreamController<TestEvent>();
        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();

        unawaited(
          TestCLIRunner.test(
            cwd: tempDirectory.path,
            logger: logger,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            testType: TestRunType.flutter,
            overrideTestRunner: testRunner(controller.stream),
          ),
        );

        await Future<void>.delayed(const Duration(milliseconds: 1100));

        controller
          ..add(const DoneTestEvent(success: true, time: 0))
          ..add(const ExitTestEvent(exitCode: 0, time: 0));

        await Future<void>.delayed(Duration.zero);

        expect(
          stdoutLogs,
          equals([
            'Running "flutter test" in . ...\n',
            '\x1B[2K\r00:00 ...',
            contains('All tests passed!'),
          ]),
        );
      });

      test(
        'keeps ticking while tests report with the failures-only reporter',
        () async {
          final tempDirectory = Directory.systemTemp.createTempSync();
          addTearDown(() => tempDirectory.deleteSync(recursive: true));

          final controller = StreamController<TestEvent>();
          File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
          Directory(p.join(tempDirectory.path, 'test')).createSync();

          unawaited(
            TestCLIRunner.test(
              cwd: tempDirectory.path,
              logger: logger,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
              testType: TestRunType.flutter,
              reporter: TestReporter.failuresOnly,
              forceAnsi: true,
              overrideTestRunner: testRunner(controller.stream),
            ),
          );

          // A test reporting does not stop the ticks.
          controller.add(
            const MessageTestEvent(
              testID: 1,
              messageType: 'print',
              message: 'noise',
              time: 0,
            ),
          );
          await Future<void>.delayed(const Duration(milliseconds: 1200));

          controller
            ..add(const DoneTestEvent(success: true, time: 0))
            ..add(const ExitTestEvent(exitCode: 0, time: 0));

          await Future<void>.delayed(Duration.zero);

          expect(stdoutLogs, contains(endsWith(' ...')));
          expect(stdoutLogs, isNot(contains(contains('noise'))));
          expect(stdoutLogs.last, contains('All tests passed!'));
        },
      );

      test('stops ticking at the first test event without ANSI output with '
          'the failures-only reporter', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        final controller = StreamController<TestEvent>();
        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();

        unawaited(
          TestCLIRunner.test(
            cwd: tempDirectory.path,
            logger: logger,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            testType: TestRunType.flutter,
            reporter: TestReporter.failuresOnly,
            forceAnsi: false,
            overrideTestRunner: testRunner(controller.stream),
          ),
        );

        controller.add(
          const MessageTestEvent(
            testID: 1,
            messageType: 'print',
            message: 'noise',
            time: 0,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 1200));

        controller
          ..add(const DoneTestEvent(success: true, time: 0))
          ..add(const ExitTestEvent(exitCode: 0, time: 0));
        await Future<void>.delayed(Duration.zero);

        expect(stdoutLogs, isNot(contains(endsWith(' ...'))));
      });

      test('stops ticking once the summary is printed with the failures-only '
          'reporter', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        final controller = StreamController<TestEvent>();
        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();

        unawaited(
          TestCLIRunner.test(
            cwd: tempDirectory.path,
            logger: logger,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            testType: TestRunType.flutter,
            reporter: TestReporter.failuresOnly,
            overrideTestRunner: testRunner(controller.stream),
          ),
        );

        controller.add(const DoneTestEvent(success: true, time: 0));
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        controller.add(const ExitTestEvent(exitCode: 0, time: 0));
        await Future<void>.delayed(Duration.zero);

        expect(stdoutLogs.last, contains('All tests passed!'));
      });

      test('runs tests (passing)', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        await expectLater(
          TestCLIRunner.test(
            cwd: tempDirectory.path,
            logger: logger,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            testType: TestRunType.flutter,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                ...passingJsonOutput.map(TestEvent.fromJson),
                const ExitTestEvent(exitCode: 0, time: 0),
              ]),
            ),
          ),
          completion(equals([ExitCode.success.code])),
        );
        expect(
          stdoutLogs,
          equals([
            'Running "flutter test" in . ...\n',
            '\x1B[2K\r00:02 +1: CounterCubit initial state is 0',
            '''\x1B[2K\r00:02 +2: CounterCubit emits [1] when increment is called''',
            '''\x1B[2K\r00:02 +3: CounterCubit emits [-1] when decrement is called''',
            '\x1B[2K\r00:03 +4: App renders CounterPage',
            '\x1B[2K\r00:03 +5: CounterPage renders CounterView',
            '\x1B[2K\r00:03 +6: CounterView renders current count',
            '''\x1B[2K\r00:03 +7: CounterView calls increment when increment button is tapped''',
            '''\x1B[2K\r00:03 +8: CounterView calls decrement when decrement button is tapped''',
            '\x1B[2K\r00:04 +8: All tests passed!\n',
          ]),
        );
        expect(stderrLogs, isEmpty);
      });

      test('runs tests (passing) with forced ansi output', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();

        await expectLater(
          TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                ...passingJsonOutput.map(TestEvent.fromJson),
                const ExitTestEvent(exitCode: 0, time: 0),
              ]),
            ),
            logger: logger,
            forceAnsi: true,
          ),
          completion(equals([ExitCode.success.code])),
        );

        expect(
          stdoutLogs,
          equals([
            'Running "flutter test" in . ...\n',
            '''\x1B[2K\r\x1B[90m00:02\x1B[0m \x1B[92m+1\x1B[0m: CounterCubit initial state is 0''',
            '''\x1B[2K\r\x1B[90m00:02\x1B[0m \x1B[92m+2\x1B[0m: CounterCubit emits [1] when increment is called''',
            '''\x1B[2K\r\x1B[90m00:02\x1B[0m \x1B[92m+3\x1B[0m: CounterCubit emits [-1] when decrement is called''',
            '''\x1B[2K\r\x1B[90m00:03\x1B[0m \x1B[92m+4\x1B[0m: App renders CounterPage''',
            '''\x1B[2K\r\x1B[90m00:03\x1B[0m \x1B[92m+5\x1B[0m: CounterPage renders CounterView''',
            '''\x1B[2K\r\x1B[90m00:03\x1B[0m \x1B[92m+6\x1B[0m: CounterView renders current count''',
            '''\x1B[2K\r\x1B[90m00:03\x1B[0m \x1B[92m+7\x1B[0m: ...rView calls increment when increment button is tapped''',
            '''\x1B[2K\r\x1B[90m00:03\x1B[0m \x1B[92m+8\x1B[0m: ...rView calls decrement when decrement button is tapped''',
            '''\x1B[2K\r\x1B[90m\x1B[90m00:04\x1B[0m\x1B[0m \x1B[92m+8\x1B[0m: \x1B[92mAll tests passed!\x1B[0m\n''',
          ]),
        );
        expect(stderrLogs, isEmpty);
      });

      test('runs tests (failing)', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        await expectLater(
          TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                ...failingJsonOutput(tempDirectory.path)
                    .map(TestEvent.fromJson),
                const ExitTestEvent(exitCode: 1, time: 0),
              ]),
            ),
            logger: logger,
          ),
          completion(equals([ExitCode.unavailable.code])),
        );
        expect(
          stdoutLogs,
          equals([
            'Running "flutter test" in . ...\n',
            '\x1B[2K\r00:11 -1: CounterCubit initial state is 0',
            '''\x1B[2K\r00:11 +1 -1: CounterCubit emits [1] when increment is called''',
            '''\x1B[2K\r00:11 +2 -1: CounterCubit emits [-1] when decrement is called''',
            '\x1B[2K\r00:11 +3 -1: App renders CounterPage',
            '\x1B[2K\r00:12 +4 -1: CounterPage renders CounterView',
            '\x1B[2K\r00:12 +5 -1: CounterView renders current count',
            '''\x1B[2K\r00:12 +6 -1: CounterView calls increment when increment button is tapped''',
            '''\x1B[2K\r00:12 +7 -1: CounterView calls decrement when decrement button is tapped''',
            '\x1B[2K\r00:12 +7 -1: Some tests failed.\n',
          ]),
        );

        final testPath = p.join(
          'test',
          'counter',
          'cubit',
          'counter_cubit_test.dart',
        );

        expect(
          stderrLogs,
          equals([
            '\x1B[2K\rExpected: <1>\n'
                '  Actual: <0>\n',
            '''\x1B[2K\rpackage:test_api                                    expect\n'''
                'package:flutter_test/src/widget_tester.dart 455:16  expect\n'
                'test/counter/cubit/counter_cubit_test.dart 16:7     main.<fn>.<fn>\n',
            '\x1B[2K\rCounterCubit initial state is 0 ${tempDirectory.path}/test/counter/cubit/counter_cubit_test.dart (FAILED)',
            '\x1B[2K\rFailing Tests:\n'
                '\x1B[2K\r - $testPath \n'
                '\x1B[2K\r \t- [FAILED] CounterCubit initial state is 0\n',
          ]),
        );
      });

      test('records the failing tests of a run', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        final recorder = TestRunRecorder();

        await TestRunRecorder.runZoned(
          () => TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                ...failingJsonOutput(tempDirectory.path)
                    .map(TestEvent.fromJson),
                const ExitTestEvent(exitCode: 1, time: 0),
              ]),
            ),
            logger: logger,
          ),
          recorder: recorder,
        );

        expect(recorder.results.passed, equals(7));
        expect(recorder.results.skipped, isZero);
        expect(recorder.results.durationMs, equals(12745));
        expect(
          recorder.results.failingTests,
          equals([
            (
              file: p.relative(
                p.join(
                  tempDirectory.path,
                  'test',
                  'counter',
                  'cubit',
                  'counter_cubit_test.dart',
                ),
              ),
              name: 'CounterCubit initial state is 0',
              error: 'Expected: <1> Actual: <0>',
            ),
          ]),
        );
      });

      test('records a failing test only once when it reports more than one '
          'error', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        final recorder = TestRunRecorder();

        await TestRunRecorder.runZoned(
          () => TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                SuiteTestEvent(
                  suite: TestSuite(
                    id: 0,
                    platform: 'vm',
                    path: p.join(tempDirectory.path, 'test', 'a_test.dart'),
                  ),
                  time: 0,
                ),
                TestStartEvent(
                  test: Test(
                    id: 1,
                    name: 'a fails twice',
                    suiteID: 0,
                    groupIDs: const [],
                    metadata: TestMetadata(skip: false),
                  ),
                  time: 0,
                ),
                const ErrorTestEvent(
                  testID: 1,
                  error: 'first error',
                  stackTrace: '',
                  isFailure: true,
                  time: 0,
                ),
                const ErrorTestEvent(
                  testID: 1,
                  error: 'second error',
                  stackTrace: '',
                  isFailure: true,
                  time: 0,
                ),
                const TestDoneEvent(
                  testID: 1,
                  result: TestResult.failure,
                  skipped: false,
                  hidden: false,
                  time: 0,
                ),
                const DoneTestEvent(success: false, time: 0),
                const ExitTestEvent(exitCode: 1, time: 0),
              ]),
            ),
            logger: logger,
          ),
          recorder: recorder,
        );

        final failingTest = recorder.results.failingTests.single;
        expect(failingTest.name, equals('a fails twice'));
        expect(failingTest.error, equals('first error'));
      });

      test('reports a test whose start event was never received', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        final recorder = TestRunRecorder();

        await expectLater(
          TestRunRecorder.runZoned(
            () => TestCLIRunner.test(
              testType: TestRunType.flutter,
              cwd: tempDirectory.path,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
              overrideTestRunner: testRunner(
                Stream.fromIterable([
                  const TestDoneEvent(
                    testID: 7,
                    result: TestResult.success,
                    skipped: false,
                    hidden: false,
                    time: 0,
                  ),
                  const ErrorTestEvent(
                    testID: 8,
                    error: 'oops',
                    stackTrace: '',
                    isFailure: true,
                    time: 0,
                  ),
                  const TestDoneEvent(
                    testID: 8,
                    result: TestResult.failure,
                    skipped: false,
                    hidden: false,
                    time: 0,
                  ),
                  const DoneTestEvent(success: false, time: 0),
                  const ExitTestEvent(exitCode: 1, time: 0),
                ]),
              ),
              logger: logger,
            ),
            recorder: recorder,
          ),
          completion(equals([ExitCode.unavailable.code])),
          reason:
              'The run reports the results it received instead of '
              'crashing on the missing test.',
        );

        final testDirectory = p.join(tempDirectory.path, 'test');
        expect(
          stdoutLogs,
          containsAllInOrder([
            '\x1B[2K\r00:00 +1: Unknown test (id: 7)',
            '\x1B[2K\r00:00 +1 -1: Unknown test (id: 8)',
            '\x1B[2K\r00:00 +1 -1: Some tests failed.\n',
          ]),
        );
        expect(
          stderrLogs,
          equals([
            '\x1B[2K\roops',
            '\x1B[2K\rUnknown test (id: 8) $testDirectory (FAILED)',
            '\x1B[2K\rFailing Tests:\n'
                '\x1B[2K\r - test \n'
                '\x1B[2K\r \t- [FAILED] Unknown test (id: 8)\n',
          ]),
        );
        expect(recorder.results.passed, equals(1));
        expect(
          recorder.results.failingTests,
          equals([
            (
              file: p.relative(testDirectory),
              name: 'Unknown test (id: 8)',
              error: 'oops',
            ),
          ]),
        );
      });

      test('reports a test whose suite event was never received', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();

        await expectLater(
          TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                TestStartEvent(
                  test: Test(
                    id: 1,
                    name: 'a passes without a suite',
                    suiteID: 99,
                    groupIDs: const [],
                    metadata: TestMetadata(skip: false),
                  ),
                  time: 0,
                ),
                const TestDoneEvent(
                  testID: 1,
                  result: TestResult.success,
                  skipped: false,
                  hidden: false,
                  time: 0,
                ),
                const DoneTestEvent(success: true, time: 0),
                const ExitTestEvent(exitCode: 0, time: 0),
              ]),
            ),
            logger: logger,
          ),
          completion(equals([ExitCode.success.code])),
        );

        expect(
          stdoutLogs,
          containsAllInOrder([
            '\x1B[2K\r00:00 +1: a passes without a suite',
            '\x1B[2K\r00:00 +1: All tests passed!\n',
          ]),
        );
        expect(stderrLogs, isEmpty);
      });

      test('records a numbered bundle that failed to load', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        final recorder = TestRunRecorder();
        final events = jsonEncode(
          compilationErrorJsonOutput(tempDirectory.path),
        ).replaceAll('.test_optimizer.dart', '.test_optimizer_2.dart');

        await TestRunRecorder.runZoned(
          () => TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                for (final event in jsonDecode(events) as List<dynamic>)
                  TestEvent.fromJson(event as Map<String, dynamic>),
                const ExitTestEvent(exitCode: 1, time: 0),
              ]),
            ),
            logger: logger,
          ),
          recorder: recorder,
        );

        expect(
          recorder.results.failingTests.single.file,
          equals(p.relative(p.join(tempDirectory.path, 'test'))),
        );
      });

      test('prints what a test prints after it fails with the failures-only '
          'reporter', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();

        MessageTestEvent print(String message) => MessageTestEvent(
          testID: 1,
          messageType: 'print',
          message: message,
          time: 0,
        );

        await TestCLIRunner.test(
          testType: TestRunType.flutter,
          cwd: tempDirectory.path,
          reporter: TestReporter.failuresOnly,
          stdout: stdoutLogs.add,
          stderr: stderrLogs.add,
          overrideTestRunner: testRunner(
            Stream.fromIterable([
              SuiteTestEvent(
                suite: TestSuite(
                  id: 0,
                  platform: 'vm',
                  path: p.join(tempDirectory.path, 'test', 'a_test.dart'),
                ),
                time: 0,
              ),
              TestStartEvent(
                test: Test(
                  id: 1,
                  name: 'a fails',
                  suiteID: 0,
                  groupIDs: const [],
                  metadata: TestMetadata(skip: false),
                ),
                time: 0,
              ),
              print('before'),
              const ErrorTestEvent(
                testID: 1,
                error: 'error',
                stackTrace: '',
                isFailure: true,
                time: 0,
              ),
              print('tearDown'),
              const TestDoneEvent(
                testID: 1,
                result: TestResult.failure,
                skipped: false,
                hidden: false,
                time: 0,
              ),
              const DoneTestEvent(success: false, time: 0),
              const ExitTestEvent(exitCode: 1, time: 0),
            ]),
          ),
          logger: logger,
        );

        expect(stdoutLogs, contains(contains('before')));
        expect(stdoutLogs, contains(contains('tearDown')));
      });

      test('records failing test files relative to the directory the run '
          'started in', () async {
        final tempDirectory = Directory(
          Directory.systemTemp.createTempSync().resolveSymbolicLinksSync(),
        );
        addTearDown(() => tempDirectory.deleteSync(recursive: true));
        final original = Directory.current;
        addTearDown(() => Directory.current = original);

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        final recorder = TestRunRecorder();

        Stream<TestEvent> movingRunner({
          List<String>? arguments,
          String? workingDirectory,
          Map<String, String>? environment,
          bool runInShell = false,
        }) async* {
          // Another package's optimizer hook moves the working directory.
          Directory.current = tempDirectory;
          yield* Stream.fromIterable([
            ...compilationErrorJsonOutput(tempDirectory.path)
                .map(TestEvent.fromJson),
            const ExitTestEvent(exitCode: 1, time: 0),
          ]);
        }

        final expected = p.relative(p.join(tempDirectory.path, 'test'));
        await TestRunRecorder.runZoned(
          () => TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            overrideTestRunner: movingRunner,
            logger: logger,
          ),
          recorder: recorder,
        );

        expect(recorder.results.failingTests.single.file, equals(expected));
      });

      test('records a test file that failed to load', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        final recorder = TestRunRecorder();

        await TestRunRecorder.runZoned(
          () => TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                ...compilationErrorJsonOutput(tempDirectory.path)
                    .map(TestEvent.fromJson),
                const ExitTestEvent(exitCode: 1, time: 0),
              ]),
            ),
            logger: logger,
          ),
          recorder: recorder,
        );

        final failingTest = recorder.results.failingTests.single;
        expect(failingTest.name, equals('loading test/.test_optimizer.dart'));
        expect(
          failingTest.file,
          equals(p.relative(p.join(tempDirectory.path, 'test'))),
          reason:
              'A load failure in an optimized run points at the generated '
              "bundle, which is deleted once the run ends; the bundle's own "
              'test directory is reported instead.',
        );
        expect(
          failingTest.error,
          allOf(
            hasLength(200),
            startsWith(
              'Failed to load "test/.test_optimizer.dart": '
              'test/src/my_package_test.dart:8:18: Error: No named parameter',
            ),
            endsWith('…'),
          ),
        );
      });

      test('adds up the results of every package of a recursive run', () async {
        final rootDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => rootDirectory.deleteSync(recursive: true));

        for (final name in ['package_a', 'package_b']) {
          final packageDirectory = Directory(p.join(rootDirectory.path, name))
            ..createSync();
          File(p.join(packageDirectory.path, 'pubspec.yaml')).createSync();
          Directory(p.join(packageDirectory.path, 'test')).createSync();
        }
        final recorder = TestRunRecorder();

        await TestRunRecorder.runZoned(
          () => TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: rootDirectory.path,
            recursive: true,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                ...passingJsonOutput.map(TestEvent.fromJson),
                const ExitTestEvent(exitCode: 0, time: 0),
              ]),
            ),
            logger: logger,
          ),
          recorder: recorder,
        );

        final passingTests = passingJsonOutput.where(
          (event) =>
              event['type'] == 'testDone' &&
              event['hidden'] == false &&
              event['result'] == 'success',
        );
        expect(recorder.results.passed, equals(2 * passingTests.length));
        expect(recorder.results.durationMs, equals(2 * 4015));
        expect(recorder.results.failingTests, isEmpty);
      });

      test(
        'records failing tests followed by an unmet coverage threshold',
        () async {
          final tempDirectory = Directory.systemTemp.createTempSync();
          addTearDown(() => tempDirectory.deleteSync(recursive: true));

          File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
          Directory(p.join(tempDirectory.path, 'test')).createSync();
          final recorder = TestRunRecorder();

          final exitCode = await TestRunRecorder.runZoned(
            () => TestCLIRunner.exitCodeOf(
              () => TestCLIRunner.test(
                testType: TestRunType.flutter,
                cwd: tempDirectory.path,
                collectCoverage: true,
                minCoverage: 100,
                overrideTestRunner: testRunner(
                  Stream.fromIterable([
                    ...failingJsonOutput(tempDirectory.path)
                        .map(TestEvent.fromJson),
                    const ExitTestEvent(exitCode: 1, time: 0),
                  ]),
                  onStart: () {
                    File(p.join(tempDirectory.path, 'coverage', 'lcov.info'))
                      ..createSync(recursive: true)
                      ..writeAsStringSync(lcov95);
                  },
                ),
                logger: logger,
              ),
              logger: logger,
            ),
            recorder: recorder,
          );

          expect(exitCode, equals(ExitCode.software.code));
          expect(recorder.testsFailed, isTrue);
          expect(recorder.coverageNotMet?.coverage, equals(95));
        },
      );

      test('records nothing for a passing run', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        final recorder = TestRunRecorder();

        await TestRunRecorder.runZoned(
          () => TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                ...passingJsonOutput.map(TestEvent.fromJson),
                const ExitTestEvent(exitCode: 0, time: 0),
              ]),
            ),
            logger: logger,
          ),
          recorder: recorder,
        );

        expect(recorder.testsFailed, isFalse);
      });

      test('records the skipped tests of a run', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        final events = skipExceptionMessageJsonOutput(tempDirectory.path);
        final recorder = TestRunRecorder();

        await TestRunRecorder.runZoned(
          () => TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                ...events.map(TestEvent.fromJson),
                const ExitTestEvent(exitCode: 0, time: 0),
              ]),
            ),
            logger: logger,
          ),
          recorder: recorder,
        );

        final skippedTests = events.where(
          (event) =>
              event['type'] == 'testDone' &&
              event['hidden'] == false &&
              event['skipped'] == true,
        );
        expect(skippedTests, isNotEmpty);
        expect(recorder.results.skipped, equals(skippedTests.length));
      });

      test(
        'prints only what failing tests print with the failures-only reporter',
        () async {
          final tempDirectory = Directory.systemTemp.createTempSync();
          addTearDown(() => tempDirectory.deleteSync(recursive: true));

          File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
          Directory(p.join(tempDirectory.path, 'test')).createSync();
          await TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            reporter: TestReporter.failuresOnly,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                ...skipExceptionMessageJsonOutput(tempDirectory.path)
                    .map(TestEvent.fromJson),
                const ExitTestEvent(exitCode: 0, time: 0),
              ]),
            ),
            logger: logger,
          );

          expect(
            stdoutLogs,
            equals([
              'Running "flutter test" in . ...\n',
              '\x1B[2K\r00:05 +8 -1 ~2: Some tests failed.\n',
            ]),
          );
          expect(stderrLogs, contains(contains('EXCEPTION CAUGHT')));
          expect(stderrLogs, contains(endsWith('(FAILED)\n')));
        },
      );

      test('runs tests (noisy)', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        await expectLater(
          TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                ...skipExceptionMessageJsonOutput(tempDirectory.path)
                    .map(TestEvent.fromJson),
                const ExitTestEvent(exitCode: 0, time: 0),
              ]),
            ),
            logger: logger,
          ),
          completion(equals([ExitCode.success.code])),
        );
        expect(
          stdoutLogs,
          equals([
            'Running "flutter test" in . ...\n',
            '\x1B[2K\rSkip: currently failing (see issue 1234)\n',
            '\x1B[2K\r(suite) ${tempDirectory.path}/test/counter/view/other_test.dart (SKIPPED)\n',
            '\x1B[2K\r00:00 ~1: (suite)',
            '\x1B[2K\rCounterCubit initial state is 0 ${tempDirectory.path}/test/counter/cubit/counter_cubit_test.dart (SKIPPED)\n',
            '\x1B[2K\r00:02 ~2: CounterCubit initial state is 0',
            '''\x1B[2K\r00:02 +1 ~2: CounterCubit emits [1] when increment is called''',
            '''\x1B[2K\r00:02 +2 ~2: CounterCubit emits [-1] when decrement is called''',
            '''\x1B[2K\r00:02 +3 ~2: ...a really long test name that should get truncated by very_good test''',
            '\x1B[2K\r00:03 +3 -1 ~2: App renders CounterPage',
            '\x1B[2K\rhello\n',
            '\x1B[2K\r00:04 +4 -1 ~2: CounterPage renders CounterView',
            '\x1B[2K\r00:04 +5 -1 ~2: CounterView renders current count',
            '''\x1B[2K\r00:04 +6 -1 ~2: CounterView calls increment when increment button is tapped''',
            '''\x1B[2K\r00:04 +7 -1 ~2: CounterView calls decrement when decrement button is tapped''',
            '''\x1B[2K\r00:05 +8 -1 ~2: ...tiline test name that should be well processed by very_good test''',
            '\x1B[2K\r00:05 +8 -1 ~2: Some tests failed.\n',
          ]),
        );
        expect(
          stderrLogs,
          equals([
            '''\x1B[2K\r══╡ EXCEPTION CAUGHT BY FLUTTER TEST FRAMEWORK ╞════════════════════════════════════════════════════\n'''
                'The following _Exception was thrown running a test:\n'
                'Exception: oops\n'
                '\n'
                'When the exception was thrown, this was the stack:\n'
                '#0      main.<anonymous closure>.<anonymous closure> (file://${tempDirectory.path}/test/app/view/app_test.dart:15:7)\n'
                '#1      main.<anonymous closure>.<anonymous closure> (file://${tempDirectory.path}/test/app/view/app_test.dart:14:40)\n'
                '#2      testWidgets.<anonymous closure>.<anonymous closure> (package:flutter_test/src/widget_tester.dart:170:29)\n'
                '<asynchronous suspension>\n'
                '<asynchronous suspension>\n'
                '(elided one frame from package:stack_trace)\n'
                '\n'
                'The test description was:\n'
                '  renders CounterPage\n'
                '''════════════════════════════════════════════════════════════════════════════════════════════════════''',
            '\x1B[2K\rTest failed. See exception logs above.\n'
                'The test description was: renders CounterPage',
            '\x1B[2K\rApp renders CounterPage ${tempDirectory.path}/test/app/view/app_test.dart (FAILED)',
            '\x1B[2K\rFailing Tests:\n'
                '\x1B[2K\r - '
                '${p.join('test', 'app', 'view', 'app_test.dart')} \n'
                '\x1B[2K\r \t- [ERROR] App renders CounterPage\n',
          ]),
        );
      });

      test('runs tests (error)', () async {
        const exception = 'oops';

        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        final controller = StreamController<TestEvent>();
        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        controller
          ..addError(exception)
          ..add(const ExitTestEvent(exitCode: 1, time: 0));
        await expectLater(
          TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            overrideTestRunner: testRunner(controller.stream),
            logger: logger,
          ),
          completion(equals([ExitCode.unavailable.code])),
        );
        expect(stderrLogs.first, equals('\x1B[2K\r$exception'));
        expect(stderrLogs[1], startsWith('\x1B[2K\r'));
      });

      test('runs tests (error w/stackTrace)', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        await expectLater(
          TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                SuiteTestEvent(
                  suite: TestSuite(
                    id: 4,
                    platform: 'vm',
                    path: '${tempDirectory.path}/test/app/view/app_test.dart',
                  ),
                  time: 0,
                ),
                GroupTestEvent(
                  group: TestGroup(
                    id: 10,
                    suiteID: 4,
                    name: 'CounterCubit',
                    metadata: TestMetadata(skip: false),
                    testCount: 1,
                  ),
                  time: 0,
                ),
                TestStartEvent(
                  test: Test(
                    id: 0,
                    name: 'CounterCubit emits [1] when increment is called',
                    suiteID: 4,
                    groupIDs: [10],
                    metadata: TestMetadata(skip: false),
                  ),
                  time: 0,
                ),
                ErrorTestEvent(
                  testID: 0,
                  error: 'error',
                  stackTrace: stack_trace.Trace.parse(
                    'test/example_test.dart 4 main',
                  ).toString(),
                  isFailure: true,
                  time: 0,
                ),
                const DoneTestEvent(success: false, time: 0),
                const ExitTestEvent(exitCode: 1, time: 0),
              ]),
            ),
            logger: logger,
          ),
          completion(equals([ExitCode.unavailable.code])),
        );
        expect(
          stderrLogs,
          equals([
            '\x1B[2K\rerror',
            '\x1B[2K\r${p.join('test', 'example_test.dart')} 4  main\n',
            '\x1B[2K\rFailing Tests:\n'
                '\x1B[2K\r - '
                '${p.join('test', 'app', 'view', 'app_test.dart')} \n'
                '''\x1B[2K\r \t- [FAILED] CounterCubit emits [1] when increment is called\n''',
          ]),
        );
      });

      test('runs tests (compilation error)', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();

        final testEventStream = Stream.fromIterable([
          ...compilationErrorJsonOutput(tempDirectory.path)
              .map(TestEvent.fromJson),
          const ExitTestEvent(exitCode: 1, time: 0),
        ]);

        await expectLater(
          TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            overrideTestRunner: testRunner(testEventStream),
            logger: logger,
          ),
          completion(equals([ExitCode.unavailable.code])),
        );

        expect(
          stdoutLogs,
          containsAllInOrder([
            '\x1B[2K\r00:00 -1: loading test/.test_optimizer.dart',
            '\x1B[2K\r00:00 -1: Some tests failed.\n',
          ]),
        );
        expect(
          stderrLogs,
          containsAll([
            '\x1B[2K\rFailed to load "test/.test_optimizer.dart":\n'
                "test/src/my_package_test.dart:8:18: Error: No named parameter with the name 'thing'.\n"
                '    expect(Thing(thing: true), isNull);\n'
                '                 ^^^^^\n'
                "lib/compilation_error.dart:2:9: Context: Found this candidate, but the arguments don't match.\n"
                '  const Thing();\n'
                '        ^^^^^',
          ]),
        );
      });

      test('runs tests w/out logs', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        await expectLater(
          TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                const DoneTestEvent(success: true, time: 0),
                const ExitTestEvent(exitCode: 0, time: 0),
              ]),
            ),
            logger: logger,
          ),
          completion(equals([ExitCode.success.code])),
        );
      });

      test('runs tests w/args', () async {
        const arguments = ['-x', 'e2e', '-j', '1'];

        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        await expectLater(
          TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            arguments: arguments,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                const DoneTestEvent(success: true, time: 0),
                const ExitTestEvent(exitCode: 0, time: 0),
              ]),
            ),
            logger: logger,
          ),
          completion(equals([ExitCode.success.code])),
        );
        expect(
          stdoutLogs,
          equals([
            'Running "flutter test" in . ...\n',
            contains('All tests passed!'),
          ]),
        );
        expect(testRunnerArgs, equals(arguments));
      });

      test('runs tests w/randomSeed', () async {
        const seed = 'seed';

        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        await expectLater(
          TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            randomSeed: seed,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                const DoneTestEvent(success: true, time: 0),
                const ExitTestEvent(exitCode: 0, time: 0),
              ]),
            ),
            logger: logger,
          ),
          completion(equals([ExitCode.success.code])),
        );
        expect(
          stdoutLogs,
          equals([
            'Running "flutter test" in . ...\n',
            'Shuffling test order with --test-randomize-ordering-seed=$seed\n',
            contains('All tests passed!'),
          ]),
        );
        expect(
          testRunnerArgs,
          equals(['--test-randomize-ordering-seed', seed]),
        );
      });

      test('runs flutter tests w/coverage', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        final lcovFile = File(
          p.join(tempDirectory.path, 'coverage', 'lcov.info'),
        );
        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        lcovFile.createSync(recursive: true);

        await expectLater(
          TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            collectCoverage: true,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                const DoneTestEvent(success: true, time: 0),
                const ExitTestEvent(exitCode: 0, time: 0),
              ]),
              onStart: () {
                expect(lcovFile.existsSync(), isFalse);
                lcovFile.createSync(recursive: true);
              },
            ),
            logger: logger,
          ),
          completion(equals([ExitCode.success.code])),
        );
        expect(
          stdoutLogs,
          equals([
            'Running "flutter test" in . ...\n',
            contains('All tests passed!'),
          ]),
        );
        expect(testRunnerArgs, equals(['--coverage', '--no-dds']));
      });

      test('runs flutter tests w/coverage', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        final lcovFile = File(
          p.join(tempDirectory.path, 'coverage', 'lcov.info'),
        );
        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        lcovFile.createSync(recursive: true);

        await expectLater(
          TestCLIRunner.test(
            testType: TestRunType.dart,
            cwd: tempDirectory.path,
            collectCoverage: true,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                const DoneTestEvent(success: true, time: 0),
                const ExitTestEvent(exitCode: 0, time: 0),
              ]),
              onStart: () {
                expect(lcovFile.existsSync(), isFalse);
                writeDartCoverage(tempDirectory.path);
              },
            ),
            logger: logger,
          ),
          completion(equals([ExitCode.success.code])),
        );
        expect(
          stdoutLogs,
          equals([
            'Running "dart test" in . ...\n',
            contains('All tests passed!'),
          ]),
        );
        expect(testRunnerArgs, equals(['--coverage=coverage']));
      });

      test(
        'resolves dart coverage package_config from the pub workspace root',
        () async {
          final workspaceRoot = Directory.systemTemp.createTempSync();
          addTearDown(() => workspaceRoot.deleteSync(recursive: true));

          final member = Directory(
            p.join(workspaceRoot.path, 'packages', 'foo'),
          )..createSync(recursive: true);
          File(p.join(member.path, 'pubspec.yaml')).createSync();
          Directory(p.join(member.path, 'test')).createSync();
          File(p.join(member.path, 'lib', 'foo.dart'))
            ..createSync(recursive: true)
            ..writeAsStringSync('void foo() {}');

          File(p.join(workspaceRoot.path, '.dart_tool', 'package_config.json'))
            ..createSync(recursive: true)
            ..writeAsStringSync(
              '{"configVersion":2,"packages":['
              '{"name":"foo","rootUri":"../packages/foo","packageUri":"lib/"}'
              ']}',
            );

          final lcovFile = File(p.join(member.path, 'coverage', 'lcov.info'));

          final originalCwd = Directory.current;
          addTearDown(() => Directory.current = originalCwd);
          Directory.current = member;

          await expectLater(
            TestCLIRunner.test(
              testType: TestRunType.dart,
              cwd: member.path,
              collectCoverage: true,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
              overrideTestRunner: testRunner(
                Stream.fromIterable([
                  const DoneTestEvent(success: true, time: 0),
                  const ExitTestEvent(exitCode: 0, time: 0),
                ]),
                onStart: () {
                  File(p.join(member.path, 'coverage', 'coverage.json'))
                    ..createSync(recursive: true)
                    ..writeAsStringSync(
                      '{"coverage":['
                      '{"source":"package:foo/foo.dart","hits":[1,1]}'
                      ']}',
                    );
                },
              ),
              logger: logger,
            ),
            completion(equals([ExitCode.success.code])),
          );
          expect(
            File(p.join(member.path, '.dart_tool', 'package_config.json'))
                .existsSync(),
            isFalse,
          );
          expect(lcovFile.existsSync(), isTrue);
          expect(
            lcovFile.readAsStringSync(),
            contains('SF:${p.join('lib', 'foo.dart')}'),
          );
        },
      );

      test('runs dart tests w/coverage and checkIgnore', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        final lcovFile = File(
          p.join(tempDirectory.path, 'coverage', 'lcov.info'),
        );
        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        lcovFile.createSync(recursive: true);

        await expectLater(
          TestCLIRunner.test(
            testType: TestRunType.dart,
            cwd: tempDirectory.path,
            logger: logger,
            checkIgnore: true,
            collectCoverage: true,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                const DoneTestEvent(success: true, time: 0),
                const ExitTestEvent(exitCode: 0, time: 0),
              ]),
              onStart: () {
                expect(lcovFile.existsSync(), isFalse);
                writeDartCoverage(tempDirectory.path);
              },
            ),
          ),
          completion(equals([ExitCode.success.code])),
        );
        expect(testRunnerArgs, equals(['--coverage=coverage']));
      });

      test('runs tests w/coverage + min-coverage 100 (pass)', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();

        await expectLater(
          TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            logger: logger,
            minCoverage: 100,
            collectCoverage: true,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                const DoneTestEvent(success: true, time: 0),
                const ExitTestEvent(exitCode: 0, time: 0),
              ]),
              onStart: () {
                File(p.join(tempDirectory.path, 'coverage', 'lcov.info'))
                  ..createSync(recursive: true)
                  ..writeAsStringSync(lcov100);
              },
            ),
          ),
          completion(equals([ExitCode.success.code])),
        );
        expect(
          stdoutLogs,
          equals([
            'Running "flutter test" in . ...\n',
            contains('All tests passed!'),
          ]),
        );
        expect(testRunnerArgs, equals(['--coverage', '--no-dds']));
      });

      test('runs tests w/coverage + min-coverage 100 (fail)', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();

        await expectLater(
          () => TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            collectCoverage: true,
            minCoverage: 100,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                const DoneTestEvent(success: true, time: 0),
                const ExitTestEvent(exitCode: 0, time: 0),
              ]),
              onStart: () {
                File(p.join(tempDirectory.path, 'coverage', 'lcov.info'))
                  ..createSync(recursive: true)
                  ..writeAsStringSync(lcov95);
              },
            ),
            logger: logger,
          ),
          throwsA(
            isA<MinCoverageNotMet>().having(
              (e) => e.coverage,
              'coverage',
              95.0,
            ),
          ),
        );
        expect(
          stdoutLogs,
          equals([
            'Running "flutter test" in . ...\n',
            contains('All tests passed!'),
          ]),
        );
        expect(stderrLogs, isEmpty);
        expect(testRunnerArgs, equals(['--coverage', '--no-dds']));
      });

      group('when the test runner left no coverage behind', () {
        late Directory tempDirectory;

        setUp(() {
          tempDirectory = Directory.systemTemp.createTempSync();
          addTearDown(() => tempDirectory.deleteSync(recursive: true));
          File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
          Directory(p.join(tempDirectory.path, 'test')).createSync();
        });

        for (final testType in TestRunType.values) {
          test('throws $CoverageReportMissing after a ${testType.name} test '
              'run that succeeded', () async {
            await expectLater(
              TestCLIRunner.test(
                testType: testType,
                cwd: tempDirectory.path,
                logger: logger,
                collectCoverage: true,
                stdout: stdoutLogs.add,
                stderr: stderrLogs.add,
                overrideTestRunner: testRunner(
                  Stream.fromIterable([
                    const DoneTestEvent(success: true, time: 0),
                    const ExitTestEvent(exitCode: 0, time: 0),
                  ]),
                ),
              ),
              throwsA(
                isA<CoverageReportMissing>().having(
                  (e) => e.packageRoot,
                  'packageRoot',
                  tempDirectory.path,
                ),
              ),
            );
          });
        }

        test('fails a run that failed before running any test', () async {
          await expectLater(
            TestCLIRunner.test(
              testType: TestRunType.flutter,
              cwd: tempDirectory.path,
              logger: logger,
              collectCoverage: true,
              minCoverage: 100,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
              overrideTestRunner: testRunner(
                Stream.fromIterable([
                  const ExitTestEvent(exitCode: 1, time: 0),
                ]),
              ),
            ),
            completion(equals([ExitCode.unavailable.code])),
          );
        });

        test('reports the failing tests of a run that reported them', () async {
          await expectLater(
            TestCLIRunner.test(
              testType: TestRunType.flutter,
              cwd: tempDirectory.path,
              logger: logger,
              collectCoverage: true,
              minCoverage: 100,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
              overrideTestRunner: testRunner(
                Stream.fromIterable([
                  ...compilationErrorJsonOutput(tempDirectory.path)
                      .map(TestEvent.fromJson),
                  const ExitTestEvent(exitCode: 1, time: 0),
                ]),
              ),
            ),
            completion(equals([ExitCode.unavailable.code])),
          );
        });

        test('succeeds when the run was interrupted', () async {
          await ProcessSignalOverrides.runZoned(() async {
            Stream<TestEvent> runner({
              List<String>? arguments,
              String? workingDirectory,
              Map<String, String>? environment,
              bool runInShell = false,
            }) {
              Timer.run(() => ProcessSignalOverrides.current?.addSIGINT());
              return StreamController<TestEvent>().stream;
            }

            await expectLater(
              TestCLIRunner.test(
                testType: TestRunType.flutter,
                cwd: tempDirectory.path,
                logger: logger,
                collectCoverage: true,
                minCoverage: 100,
                stdout: stdoutLogs.add,
                stderr: stderrLogs.add,
                overrideTestRunner: runner,
              ),
              completion(equals([ExitCode.success.code])),
            );
          }, sigintStream: StreamController<ProcessSignal>().stream);
        });
      });

      test(
        'runs tests w/coverage + min-coverage 100 + exclude coverage (pass)',
        () async {
          final tempDirectory = Directory.systemTemp.createTempSync();
          addTearDown(() => tempDirectory.deleteSync(recursive: true));

          File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
          Directory(p.join(tempDirectory.path, 'test')).createSync();

          await expectLater(
            TestCLIRunner.test(
              testType: TestRunType.flutter,
              cwd: tempDirectory.path,
              collectCoverage: true,
              minCoverage: 100,
              excludeFromCoverage:
                  'bloc/packages/bloc/lib/src/bloc_observer.dart',
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
              overrideTestRunner: testRunner(
                Stream.fromIterable([
                  const DoneTestEvent(success: true, time: 0),
                  const ExitTestEvent(exitCode: 0, time: 0),
                ]),
                onStart: () {
                  File(p.join(tempDirectory.path, 'coverage', 'lcov.info'))
                    ..createSync(recursive: true)
                    ..writeAsStringSync(lcov95);
                },
              ),
              logger: logger,
            ),
            completion(equals([ExitCode.success.code])),
          );
          expect(
            stdoutLogs,
            equals([
              'Running "flutter test" in . ...\n',
              contains('All tests passed!'),
            ]),
          );
          expect(stderrLogs, isEmpty);
          expect(testRunnerArgs, equals(['--coverage', '--no-dds']));
        },
      );

      test('runs tests w/coverage + min-coverage 100 + recursive (pass)', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();

        final tempNestedDirectory = Directory(
          p.join(tempDirectory.path, 'test'),
        )..createSync();
        File(p.join(tempNestedDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempNestedDirectory.path, 'test')).createSync();

        await expectLater(
          TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            collectCoverage: true,
            minCoverage: 100,
            recursive: true,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                const DoneTestEvent(success: true, time: 0),
                const ExitTestEvent(exitCode: 0, time: 0),
              ]),
              onStart: () {
                File(p.join(tempDirectory.path, 'coverage', 'lcov.info'))
                  ..createSync(recursive: true)
                  ..writeAsStringSync(lcov100);
                File(p.join(tempNestedDirectory.path, 'coverage', 'lcov.info'))
                  ..createSync(recursive: true)
                  ..writeAsStringSync(lcov100);
              },
            ),
            logger: logger,
          ),
          completion(equals([ExitCode.success.code, ExitCode.success.code])),
        );

        final nestedRelativePath = p.relative(
          tempNestedDirectory.path,
          from: tempDirectory.path,
        );
        final relativePathPrefix = '.${p.context.separator}';

        expect(
          stdoutLogs,
          unorderedEquals([
            '''Running "flutter test" in $relativePathPrefix$nestedRelativePath ...\n''',
            contains('All tests passed!'),
            'Running "flutter test" in . ...\n',
            contains('All tests passed!'),
          ]),
        );
        expect(
          testRunnerArgs,
          equals(['--coverage', '--no-dds', '--coverage', '--no-dds']),
        );
      });

      test('runs tests w/coverage + min-coverage 100 + recursive (fail)', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();

        final tempNestedDirectory = Directory(
          p.join(tempDirectory.path, 'test'),
        )..createSync();
        File(p.join(tempNestedDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempNestedDirectory.path, 'test')).createSync();

        await expectLater(
          TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            collectCoverage: true,
            minCoverage: 100,
            recursive: true,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                const DoneTestEvent(success: true, time: 0),
                const ExitTestEvent(exitCode: 0, time: 0),
              ]),
              onStart: () {
                File(p.join(tempDirectory.path, 'coverage', 'lcov.info'))
                  ..createSync(recursive: true)
                  ..writeAsStringSync(lcov100);
                File(p.join(tempNestedDirectory.path, 'coverage', 'lcov.info'))
                  ..createSync(recursive: true)
                  ..writeAsStringSync(lcov95);
              },
            ),
            logger: logger,
          ),
          throwsA(
            isA<MinCoverageNotMet>().having(
              (e) => e.coverage,
              'coverage',
              95.0,
            ),
          ),
        );

        final nestedRelativePath = p.relative(
          tempNestedDirectory.path,
          from: tempDirectory.path,
        );
        final relativePathPrefix = '.${p.context.separator}';

        expect(
          stdoutLogs,
          unorderedEquals([
            'Running "flutter test" in '
                '. ...\n',
            contains('All tests passed!'),
            '''Running "flutter test" in $relativePathPrefix$nestedRelativePath ...\n''',
            contains('All tests passed!'),
          ]),
        );
        expect(stderrLogs, isEmpty);
        expect(
          testRunnerArgs,
          equals(['--coverage', '--no-dds', '--coverage', '--no-dds']),
        );
      });

      test('passes shard vars to the generator', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        when(
          () => hooks.preGen(
            vars: any(named: 'vars'),
            onVarsChanged: any(named: 'onVarsChanged'),
            workingDirectory: any(named: 'workingDirectory'),
          ),
        ).thenAnswer((invocation) async {
          (invocation.namedArguments[#onVarsChanged]
                  as void Function(Map<String, dynamic> vars))
              .call(<String, dynamic>{
                'package-root': tempDirectory.path,
                'tests': [
                  {'path': 'a_test.dart', 'identifier': 'a'},
                ],
              });
        });

        await expectLater(
          TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            logger: logger,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            optimizer: TestOptimizer(
              enabled: true,
              buildGenerator: generatorBuilder(),
              shardIndex: 2,
              totalShards: 3,
            ),
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                const DoneTestEvent(success: true, time: 0),
                const ExitTestEvent(exitCode: 0, time: 0),
              ]),
            ),
          ),
          completion(equals([ExitCode.success.code])),
        );

        verify(
          () => hooks.preGen(
            vars: <String, dynamic>{
              'package-root': tempDirectory.path,
              'shard-index': 2,
              'total-shards': 3,
            },
            onVarsChanged: any(named: 'onVarsChanged'),
            workingDirectory: tempDirectory.path,
          ),
        ).called(1);
      });

      test(
        'writes an empty lcov file for an empty shard with coverage',
        () async {
          final tempDirectory = Directory.systemTemp.createTempSync();
          addTearDown(() => tempDirectory.deleteSync(recursive: true));

          File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
          Directory(p.join(tempDirectory.path, 'test')).createSync();
          when(
            () => hooks.preGen(
              vars: any(named: 'vars'),
              onVarsChanged: any(named: 'onVarsChanged'),
              workingDirectory: any(named: 'workingDirectory'),
            ),
          ).thenAnswer((invocation) async {
            (invocation.namedArguments[#onVarsChanged]
                    as void Function(Map<String, dynamic> vars))
                .call(<String, dynamic>{
                  'package-root': tempDirectory.path,
                  'tests': <Map<String, String>>[],
                  'notOptimizedTests': <String>[],
                });
          });

          await expectLater(
            TestCLIRunner.test(
              testType: TestRunType.flutter,
              cwd: tempDirectory.path,
              logger: logger,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
              optimizer: TestOptimizer(
                enabled: true,
                buildGenerator: generatorBuilder(),
                shardIndex: 3,
                totalShards: 3,
              ),
              collectCoverage: true,
              overrideTestRunner: testRunner(const Stream.empty()),
            ),
            completion(equals([ExitCode.success.code])),
          );

          final lcov = File(
            p.join(tempDirectory.path, 'coverage', 'lcov.info'),
          );
          expect(lcov.existsSync(), isTrue);
          expect(lcov.lengthSync(), 0);
          expect(testRunnerArgs, isEmpty);
        },
      );

      test('succeeds without running tests when the shard is empty', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        when(
          () => hooks.preGen(
            vars: any(named: 'vars'),
            onVarsChanged: any(named: 'onVarsChanged'),
            workingDirectory: any(named: 'workingDirectory'),
          ),
        ).thenAnswer((invocation) async {
          (invocation.namedArguments[#onVarsChanged]
                  as void Function(Map<String, dynamic> vars))
              .call(<String, dynamic>{
                'package-root': tempDirectory.path,
                'tests': <Map<String, String>>[],
                'notOptimizedTests': <String>[],
              });
        });

        await expectLater(
          TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            logger: logger,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            optimizer: TestOptimizer(
              enabled: true,
              buildGenerator: generatorBuilder(),
              shardIndex: 9,
              totalShards: 9,
            ),
            overrideTestRunner: testRunner(const Stream.empty()),
          ),
          completion(equals([ExitCode.success.code])),
        );

        expect(
          stdoutLogs,
          equals([
            'Running "flutter test" in . ...\n',
            'No tests found for shard 9 in .\n',
          ]),
        );
        expect(testRunnerArgs, isEmpty);
      });

      test(
        'runs the shard when it only contains non optimized tests',
        () async {
          final tempDirectory = Directory.systemTemp.createTempSync();
          addTearDown(() => tempDirectory.deleteSync(recursive: true));

          File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
          Directory(p.join(tempDirectory.path, 'test')).createSync();
          when(
            () => hooks.preGen(
              vars: any(named: 'vars'),
              onVarsChanged: any(named: 'onVarsChanged'),
              workingDirectory: any(named: 'workingDirectory'),
            ),
          ).thenAnswer((invocation) async {
            (invocation.namedArguments[#onVarsChanged]
                    as void Function(Map<String, dynamic> vars))
                .call(<String, dynamic>{
                  'package-root': tempDirectory.path,
                  'tests': <Map<String, String>>[],
                  'notOptimizedTests': <String>['skip0_test.dart'],
                });
          });

          await expectLater(
            TestCLIRunner.test(
              testType: TestRunType.flutter,
              cwd: tempDirectory.path,
              logger: logger,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
              optimizer: TestOptimizer(
                enabled: true,
                buildGenerator: generatorBuilder(),
                shardIndex: 2,
                totalShards: 2,
              ),
              overrideTestRunner: testRunner(
                Stream.fromIterable([
                  const DoneTestEvent(success: true, time: 0),
                  const ExitTestEvent(exitCode: 0, time: 0),
                ]),
              ),
            ),
            completion(equals([ExitCode.success.code])),
          );

          expect(testRunnerArgs, contains(p.join('test', 'skip0_test.dart')));
        },
      );

      group('when no tests ran', () {
        const noTestsRanExitCode = 79;

        late Directory tempDirectory;

        setUp(() {
          tempDirectory = Directory.systemTemp.createTempSync();
          addTearDown(() => tempDirectory.deleteSync(recursive: true));

          File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
          Directory(p.join(tempDirectory.path, 'test')).createSync();
          when(
            () => hooks.preGen(
              vars: any(named: 'vars'),
              onVarsChanged: any(named: 'onVarsChanged'),
              workingDirectory: any(named: 'workingDirectory'),
            ),
          ).thenAnswer((invocation) async {
            (invocation.namedArguments[#onVarsChanged]
                    as void Function(Map<String, dynamic> vars))
                .call(<String, dynamic>{
                  'package-root': tempDirectory.path,
                  'tests': [
                    {'path': 'golden_test.dart', 'identifier': 'golden'},
                  ],
                });
          });
        });

        test('succeeds when sharding', () async {
          await expectLater(
            TestCLIRunner.test(
              testType: TestRunType.flutter,
              cwd: tempDirectory.path,
              logger: logger,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
              optimizer: TestOptimizer(
                enabled: true,
                buildGenerator: generatorBuilder(),
                shardIndex: 2,
                totalShards: 3,
              ),
              arguments: ['--exclude-tags', 'golden'],
              overrideTestRunner: testRunner(
                Stream.fromIterable([
                  const ExitTestEvent(exitCode: noTestsRanExitCode, time: 0),
                ]),
              ),
            ),
            completion(equals([ExitCode.success.code])),
          );
        });

        test('writes an empty lcov file when sharding with coverage', () async {
          await expectLater(
            TestCLIRunner.test(
              testType: TestRunType.flutter,
              cwd: tempDirectory.path,
              logger: logger,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
              optimizer: TestOptimizer(
                enabled: true,
                buildGenerator: generatorBuilder(),
                shardIndex: 2,
                totalShards: 3,
              ),
              collectCoverage: true,
              arguments: ['--exclude-tags', 'golden'],
              overrideTestRunner: testRunner(
                Stream.fromIterable([
                  const ExitTestEvent(exitCode: noTestsRanExitCode, time: 0),
                ]),
              ),
            ),
            completion(equals([ExitCode.success.code])),
          );

          final lcov = File(
            p.join(tempDirectory.path, 'coverage', 'lcov.info'),
          );
          expect(lcov.existsSync(), isTrue);
          expect(lcov.lengthSync(), 0);
        });

        for (final collectCoverage in [false, true]) {
          test('fails when not sharding '
              '${collectCoverage ? 'with' : 'without'} coverage', () async {
            await expectLater(
              TestCLIRunner.test(
                testType: TestRunType.flutter,
                cwd: tempDirectory.path,
                logger: logger,
                stdout: stdoutLogs.add,
                stderr: stderrLogs.add,
                optimizer: TestOptimizer(
                  enabled: true,
                  buildGenerator: generatorBuilder(),
                ),
                collectCoverage: collectCoverage,
                arguments: ['--exclude-tags', 'golden'],
                overrideTestRunner: testRunner(
                  Stream.fromIterable([
                    const ExitTestEvent(exitCode: noTestsRanExitCode, time: 0),
                  ]),
                ),
              ),
              completion(equals([ExitCode.unavailable.code])),
            );
          });
        }
      });

      test('runs tests w/optimizations (passing)', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        final originalVars = <String, dynamic>{
          'package-root': tempDirectory.path,
        };
        final updatedVars = <String, dynamic>{
          'package-root': tempDirectory.path,
          'foo': 'bar',
        };
        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        when(
          () => hooks.preGen(
            vars: any(named: 'vars'),
            onVarsChanged: any(named: 'onVarsChanged'),
            workingDirectory: any(named: 'workingDirectory'),
          ),
        ).thenAnswer((invocation) async {
          (invocation.namedArguments[#onVarsChanged]
                  as void Function(Map<String, dynamic> vars))
              .call(updatedVars);
        });
        await expectLater(
          TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            logger: logger,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            optimizer: TestOptimizer(
              enabled: true,
              buildGenerator: generatorBuilder(),
            ),
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                const DoneTestEvent(success: true, time: 0),
                const ExitTestEvent(exitCode: 0, time: 0),
              ]),
            ),
          ),
          completion(equals([ExitCode.success.code])),
        );
        expect(
          stdoutLogs,
          equals([
            'Running "flutter test" in . ...\n',
            contains('All tests passed!'),
          ]),
        );
        expect(
          testRunnerArgs,
          equals([p.join('test', '.test_optimizer.dart')]),
        );
        verify(() => logger.progress('Optimizing tests')).called(1);
        verify(
          () => hooks.preGen(
            vars: originalVars,
            onVarsChanged: any(named: 'onVarsChanged'),
            workingDirectory: tempDirectory.path,
          ),
        ).called(1);
        verify(
          () => generator.generate(
            any(),
            vars: updatedVars,
            fileConflictResolution: FileConflictResolution.overwrite,
          ),
        ).called(1);
        verify(() => progress.complete()).called(1);
      });

      test('runs tests w/optimizations (failing)', () async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() => tempDirectory.deleteSync(recursive: true));

        File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
        Directory(p.join(tempDirectory.path, 'test')).createSync();
        await expectLater(
          TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                SuiteTestEvent(
                  suite: TestSuite(
                    id: 4,
                    platform: 'vm',
                    path: p.join(
                      tempDirectory.path,
                      'test',
                      '.test_optimizer.dart',
                    ),
                  ),
                  time: 0,
                ),
                GroupTestEvent(
                  group: TestGroup(
                    id: 10,
                    suiteID: 4,
                    name: 'app/view/app_test.dart',
                    metadata: TestMetadata(skip: false),
                    testCount: 1,
                  ),
                  time: 0,
                ),
                GroupTestEvent(
                  group: TestGroup(
                    id: 99,
                    suiteID: 4,
                    name: 'app/view/app_test.dart CounterCubit',
                    metadata: TestMetadata(skip: false),
                    testCount: 1,
                  ),
                  time: 0,
                ),
                TestStartEvent(
                  test: Test(
                    id: 0,
                    name: 'app/view/app_test.dart CounterCubit emits [1] when increment is called',
                    suiteID: 4,
                    groupIDs: [10, 99],
                    metadata: TestMetadata(skip: false),
                  ),
                  time: 0,
                ),
                ErrorTestEvent(
                  testID: 0,
                  error: 'error',
                  stackTrace: stack_trace.Trace.parse(
                    'test/example_test.dart 4 main',
                  ).toString(),
                  isFailure: true,
                  time: 0,
                ),
                const DoneTestEvent(success: false, time: 0),
                const ExitTestEvent(exitCode: 1, time: 0),
              ]),
            ),
            logger: logger,
          ),
          completion(equals([ExitCode.unavailable.code])),
        );
        expect(
          stderrLogs,
          equals([
            '\x1B[2K\rerror',
            '\x1B[2K\r${p.join('test', 'example_test.dart')} 4  main\n',
            '\x1B[2K\rFailing Tests:\n'
                '\x1B[2K\r - '
                '${p.join('test', 'app', 'view', 'app_test.dart')} \n'
                '''\x1B[2K\r \t- [FAILED] CounterCubit emits [1] when increment is called\n''',
          ]),
        );
      });

      test(
        'pass not optimized tests along with optimized tests when optimization '
        'is enabled but there are not optimized tests as well',
        () async {
          final tempDirectory = Directory.systemTemp.createTempSync();
          addTearDown(() => tempDirectory.deleteSync(recursive: true));

          final updatedVars = <String, dynamic>{
            'package-root': tempDirectory.path,
            'notOptimizedTests': [
              p.join('app', 'view', 'app_test.dart'),
              p.join('app', 'cubit', 'cubit_test.dart'),
            ],
          };
          File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
          Directory(p.join(tempDirectory.path, 'test')).createSync();
          when(
            () => hooks.preGen(
              vars: any(named: 'vars'),
              onVarsChanged: any(named: 'onVarsChanged'),
              workingDirectory: any(named: 'workingDirectory'),
            ),
          ).thenAnswer((invocation) async {
            (invocation.namedArguments[#onVarsChanged]
                    as void Function(Map<String, dynamic> vars))
                .call(updatedVars);
          });
          await expectLater(
            TestCLIRunner.test(
              testType: TestRunType.flutter,
              cwd: tempDirectory.path,
              logger: logger,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
              optimizer: TestOptimizer(
                enabled: true,
                buildGenerator: generatorBuilder(),
              ),
              overrideTestRunner: testRunner(
                Stream.fromIterable([
                  const DoneTestEvent(success: true, time: 0),
                  const ExitTestEvent(exitCode: 0, time: 0),
                ]),
              ),
            ),
            completion(equals([ExitCode.success.code])),
          );
          expect(
            stdoutLogs,
            equals([
              'Running "flutter test" in . ...\n',
              contains('All tests passed!'),
            ]),
          );
          expect(
            testRunnerArgs,
            equals([
              p.join('test', '.test_optimizer.dart'),
              p.join('test', 'app', 'view', 'app_test.dart'),
              p.join('test', 'app', 'cubit', 'cubit_test.dart'),
            ]),
          );
        },
      );

      test(
        'do not pass not optimized tests along with optimized tests when '
        'optimization is enabled but there are no not optimized tests',
        () async {
          final tempDirectory = Directory.systemTemp.createTempSync();
          addTearDown(() => tempDirectory.deleteSync(recursive: true));

          final updatedVars = <String, dynamic>{
            'package-root': tempDirectory.path,
            'notOptimizedTests': <String>[],
          };
          File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
          Directory(p.join(tempDirectory.path, 'test')).createSync();
          when(
            () => hooks.preGen(
              vars: any(named: 'vars'),
              onVarsChanged: any(named: 'onVarsChanged'),
              workingDirectory: any(named: 'workingDirectory'),
            ),
          ).thenAnswer((invocation) async {
            (invocation.namedArguments[#onVarsChanged]
                    as void Function(Map<String, dynamic> vars))
                .call(updatedVars);
          });
          await expectLater(
            TestCLIRunner.test(
              testType: TestRunType.flutter,
              cwd: tempDirectory.path,
              logger: logger,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
              optimizer: TestOptimizer(
                enabled: true,
                buildGenerator: generatorBuilder(),
              ),
              overrideTestRunner: testRunner(
                Stream.fromIterable([
                  const DoneTestEvent(success: true, time: 0),
                  const ExitTestEvent(exitCode: 0, time: 0),
                ]),
              ),
            ),
            completion(equals([ExitCode.success.code])),
          );
          expect(
            stdoutLogs,
            equals([
              'Running "flutter test" in . ...\n',
              contains('All tests passed!'),
            ]),
          );
          expect(
            testRunnerArgs,
            equals([p.join('test', '.test_optimizer.dart')]),
          );
        },
      );

      group('excludeOptimization', () {
        late Directory tempDirectory;

        setUp(() {
          tempDirectory = Directory.systemTemp.createTempSync();
          File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
          Directory(p.join(tempDirectory.path, 'test')).createSync();
        });

        tearDown(() => tempDirectory.deleteSync(recursive: true));

        void stubPreGen(Map<String, dynamic> updatedVars) {
          when(
            () => hooks.preGen(
              vars: any(named: 'vars'),
              onVarsChanged: any(named: 'onVarsChanged'),
              workingDirectory: any(named: 'workingDirectory'),
            ),
          ).thenAnswer((invocation) async {
            (invocation.namedArguments[#onVarsChanged]
                    as void Function(Map<String, dynamic> vars))
                .call(updatedVars);
          });
        }

        Future<List<int>> runTests(List<String> excludeOptimization) {
          return TestCLIRunner.test(
            testType: TestRunType.flutter,
            cwd: tempDirectory.path,
            logger: logger,
            stdout: stdoutLogs.add,
            stderr: stderrLogs.add,
            optimizer: TestOptimizer(
              enabled: true,
              exclude: excludeOptimization,
              buildGenerator: generatorBuilder(),
            ),
            overrideTestRunner: testRunner(
              Stream.fromIterable([
                const DoneTestEvent(success: true, time: 0),
                const ExitTestEvent(exitCode: 0, time: 0),
              ]),
            ),
          );
        }

        test('runs matching tests outside of the optimized bundle', () async {
          stubPreGen(<String, dynamic>{
            'package-root': tempDirectory.path,
            'tests': [
              {'path': 'app/view/app_test.dart', 'identifier': '_a'},
              {'path': 'integration/login_test.dart', 'identifier': '_b'},
            ],
            'notOptimizedTests': <String>[],
          });

          await expectLater(
            runTests(['test/integration']),
            completion(equals([ExitCode.success.code])),
          );

          expect(
            testRunnerArgs,
            equals([
              p.join('test', '.test_optimizer.dart'),
              p.joinAll(['test', 'integration', 'login_test.dart']),
            ]),
          );
          verify(
            () => generator.generate(
              any(),
              vars: <String, dynamic>{
                'package-root': tempDirectory.path,
                'tests': [
                  {'path': 'app/view/app_test.dart', 'identifier': '_a'},
                ],
                'notOptimizedTests': ['integration/login_test.dart'],
              },
              fileConflictResolution: FileConflictResolution.overwrite,
            ),
          ).called(1);
        });

        test(
          'does not run the optimized bundle when it ends up empty',
          () async {
            stubPreGen(<String, dynamic>{
              'package-root': tempDirectory.path,
              'tests': [
                {'path': 'app/view/app_test.dart', 'identifier': '_a'},
              ],
              'notOptimizedTests': <String>[],
            });

            await expectLater(
              runTests(['test']),
              completion(equals([ExitCode.success.code])),
            );

            expect(
              testRunnerArgs,
              equals([
                p.joinAll(['test', 'app', 'view', 'app_test.dart']),
              ]),
            );
          },
        );
      });

      group('collectCoverageFrom parameter', () {
        test('passes through collectCoverageFrom to test runner', () async {
          final tempDirectory = Directory.systemTemp.createTempSync();
          addTearDown(() => tempDirectory.deleteSync(recursive: true));

          final lcovFile = File(
            p.join(tempDirectory.path, 'coverage', 'lcov.info'),
          );
          File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
          Directory(p.join(tempDirectory.path, 'test')).createSync();
          Directory(p.join(tempDirectory.path, 'lib')).createSync();
          lcovFile.createSync(recursive: true);

          await expectLater(
            TestCLIRunner.test(
              testType: TestRunType.flutter,
              cwd: tempDirectory.path,
              logger: logger,
              collectCoverage: true,
              collectCoverageFrom: CoverageCollectionMode.all,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
              overrideTestRunner: testRunner(
                Stream.fromIterable([
                  const DoneTestEvent(success: true, time: 0),
                  const ExitTestEvent(exitCode: 0, time: 0),
                ]),
                onStart: () {
                  expect(lcovFile.existsSync(), isFalse);
                  lcovFile
                    ..createSync(recursive: true)
                    ..writeAsStringSync('end_of_record\n');
                },
              ),
            ),
            completion(equals([ExitCode.success.code])),
          );
          expect(
            stdoutLogs,
            equals([
              'Running "flutter test" in . ...\n',
              contains('All tests passed!'),
            ]),
          );
          expect(testRunnerArgs, equals(['--coverage', '--no-dds']));
        });

        test(
          'creates lcov for dart tests with collectCoverageFrom all',
          () async {
            final tempDirectory = Directory.systemTemp.createTempSync();
            addTearDown(() => tempDirectory.deleteSync(recursive: true));

            final coverageDir = Directory(
              p.join(tempDirectory.path, 'coverage'),
            );
            File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
            Directory(p.join(tempDirectory.path, 'test')).createSync();
            Directory(p.join(tempDirectory.path, 'lib')).createSync();

            await expectLater(
              TestCLIRunner.test(
                testType: TestRunType.dart,
                cwd: tempDirectory.path,
                logger: logger,
                collectCoverage: true,
                collectCoverageFrom: CoverageCollectionMode.all,
                stdout: stdoutLogs.add,
                stderr: stderrLogs.add,
                overrideTestRunner: testRunner(
                  Stream.fromIterable([
                    const DoneTestEvent(success: true, time: 0),
                    const ExitTestEvent(exitCode: 0, time: 0),
                  ]),
                  onStart: () => writeDartCoverage(tempDirectory.path),
                ),
              ),
              completion(equals([ExitCode.success.code])),
            );

            expect(coverageDir.existsSync(), isTrue);
            expect(
              stdoutLogs,
              equals([
                'Running "dart test" in . ...\n',
                contains('All tests passed!'),
              ]),
            );
          },
        );

        test('respects collectCoverageFrom imports mode (default)', () async {
          final tempDirectory = Directory.systemTemp.createTempSync();
          addTearDown(() => tempDirectory.deleteSync(recursive: true));

          final lcovFile = File(
            p.join(tempDirectory.path, 'coverage', 'lcov.info'),
          );
          File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
          Directory(p.join(tempDirectory.path, 'test')).createSync();
          lcovFile.createSync(recursive: true);

          await expectLater(
            TestCLIRunner.test(
              testType: TestRunType.flutter,
              cwd: tempDirectory.path,
              logger: logger,
              collectCoverage: true,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
              overrideTestRunner: testRunner(
                Stream.fromIterable([
                  const DoneTestEvent(success: true, time: 0),
                  const ExitTestEvent(exitCode: 0, time: 0),
                ]),
                onStart: () => lcovFile.createSync(recursive: true),
              ),
            ),
            completion(equals([ExitCode.success.code])),
          );
          expect(testRunnerArgs, equals(['--coverage', '--no-dds']));
        });

        test(
          'enhances lcov with untested dart files for collectCoverageFrom all',
          () async {
            final tempDirectory = Directory.systemTemp.createTempSync();
            addTearDown(() => tempDirectory.deleteSync(recursive: true));

            final libDir = Directory(p.join(tempDirectory.path, 'lib'))
              ..createSync(recursive: true);
            File(p.join(libDir.path, 'tested.dart'))
                .writeAsStringSync('void tested() {}');
            File(p.join(libDir.path, 'untested.dart'))
                .writeAsStringSync('void unused() {}');

            File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
            Directory(p.join(tempDirectory.path, 'test')).createSync();

            final lcovFile = File(
              p.join(tempDirectory.path, 'coverage', 'lcov.info'),
            );

            await expectLater(
              TestCLIRunner.test(
                testType: TestRunType.flutter,
                cwd: tempDirectory.path,
                logger: logger,
                collectCoverage: true,
                collectCoverageFrom: CoverageCollectionMode.all,
                stdout: stdoutLogs.add,
                stderr: stderrLogs.add,
                overrideTestRunner: testRunner(
                  Stream.fromIterable([
                    const DoneTestEvent(success: true, time: 0),
                    const ExitTestEvent(exitCode: 0, time: 0),
                  ]),
                  onStart: () {
                    lcovFile
                      ..createSync(recursive: true)
                      ..writeAsStringSync(
                        'SF:lib/tested.dart\n'
                        'DA:1,1\n'
                        'LF:1\n'
                        'LH:1\n'
                        'end_of_record\n',
                      );
                  },
                ),
              ),
              completion(equals([ExitCode.success.code])),
            );

            expect(lcovFile.existsSync(), isTrue);
            final content = lcovFile.readAsStringSync();
            expect(content, contains('SF:lib/tested.dart'));
            expect(content, contains('DA:1,1'));
            expect(content, contains('SF:lib/untested.dart'));
            expect(content, contains('DA:1,0'));
            expect(content, contains('LF:1'));
            expect(content, contains('LH:0'));
          },
        );

        test('respects every space-separated exclude-coverage pattern '
            'when enhancing lcov', () async {
          final tempDirectory = Directory.systemTemp.createTempSync();
          addTearDown(() => tempDirectory.deleteSync(recursive: true));

          final libDir = Directory(p.join(tempDirectory.path, 'lib'))
            ..createSync(recursive: true);
          for (final name in [
            'main.dart',
            'untested.dart',
            'main.g.dart',
            'main.freezed.dart',
          ]) {
            File(p.join(libDir.path, name)).writeAsStringSync('void f() {}');
          }

          File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
          Directory(p.join(tempDirectory.path, 'test')).createSync();

          final lcovFile = File(
            p.join(tempDirectory.path, 'coverage', 'lcov.info'),
          );

          await expectLater(
            TestCLIRunner.test(
              testType: TestRunType.flutter,
              cwd: tempDirectory.path,
              logger: logger,
              collectCoverage: true,
              collectCoverageFrom: CoverageCollectionMode.all,
              excludeFromCoverage: '**/*.g.dart **/*.freezed.dart',
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
              overrideTestRunner: testRunner(
                Stream.fromIterable([
                  const DoneTestEvent(success: true, time: 0),
                  const ExitTestEvent(exitCode: 0, time: 0),
                ]),
                onStart: () {
                  lcovFile
                    ..createSync(recursive: true)
                    ..writeAsStringSync(
                      'SF:lib/main.dart\n'
                      'DA:1,1\n'
                      'LF:1\n'
                      'LH:1\n'
                      'end_of_record\n',
                    );
                },
              ),
            ),
            completion(equals([ExitCode.success.code])),
          );

          final lcov = lcovFile.readAsStringSync();
          expect(lcov, contains('SF:lib/untested.dart'));
          expect(lcov, isNot(contains('main.g.dart')));
          expect(lcov, isNot(contains('main.freezed.dart')));
        });
      });

      test(
        'shows uncovered lines as informational output when coverage passes',
        () async {
          final tempDirectory = Directory.systemTemp.createTempSync();
          addTearDown(() => tempDirectory.deleteSync(recursive: true));

          File(p.join(tempDirectory.path, 'pubspec.yaml')).createSync();
          Directory(p.join(tempDirectory.path, 'test')).createSync();

          await expectLater(
            TestCLIRunner.test(
              testType: TestRunType.flutter,
              cwd: tempDirectory.path,
              logger: logger,
              showUncovered: true,
              collectCoverage: true,
              stdout: stdoutLogs.add,
              stderr: stderrLogs.add,
              overrideTestRunner: testRunner(
                Stream.fromIterable([
                  const DoneTestEvent(success: true, time: 0),
                  const ExitTestEvent(exitCode: 0, time: 0),
                ]),
                onStart: () {
                  File(p.join(tempDirectory.path, 'coverage', 'lcov.info'))
                    ..createSync(recursive: true)
                    ..writeAsStringSync(lcov95);
                },
              ),
            ),
            completion(equals([ExitCode.success.code])),
          );

          expect(
            stdoutLogs,
            containsAll([
              contains('All tests passed!'),
              contains('Lines not covered:'),
            ]),
          );
        },
      );
    });
  });
}
