// Expected usage of the plugin will need to be adjacent strings due to format
// and also be longer than 80 chars.
// ignore_for_file: no_adjacent_strings_in_list, lines_longer_than_80_chars

import 'dart:io';

import 'package:args/args.dart';
import 'package:mason/mason.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as path;
import 'package:test/test.dart';
import 'package:very_good_cli/src/cli/cli.dart';
import 'package:very_good_cli/src/commands/test/test.dart';
import 'package:very_good_cli/src/very_good_config/very_good_config.dart';

import '../../../helpers/helpers.dart';

class _MockLogger extends Mock implements Logger;

class _MockArgResults extends Mock implements ArgResults;

class _MockFlutterTestCommand extends Mock implements FlutterTestCommand;

const expectedTestUsage = [
  'Run `flutter test` in a project. (Check very_good dart test for running `dart test` instead.)\n'
      '\n'
      'Usage: very_good test [arguments]\n'
      '-h, --help                                                   Print this usage information.\n'
      '    --coverage                                               Whether to collect coverage information.\n'
      '-r, --recursive                                              Run tests recursively for all nested packages.\n'
      '    --workspace                                              Run tests for every package of the Pub workspace.\n'
      '    --reporter                                               How to print the test results.\n'
      '\n'
      '          [compact] (default)                                A single line, updated continuously.\n'
      '          [failures-only]                                    Only the failing tests, with no output for the passing ones.\n'
      '\n'
      '    --package-concurrency                                    The number of packages tested at the same time, with --workspace or --recursive.\n'
      '                                                             (defaults to "1")\n'
      '    --ignore                                                 Exclude packages from testing, with --workspace or --recursive.\n'
      '    --[no-]optimization                                      Whether to apply optimizations for test performance.\n'
      '                                                             Automatically disabled when --platform is specified.\n'
      '                                                             Add the `skip_very_good_optimization` tag to specific test files to disable them individually, or use --exclude-optimization to exclude them by path.\n'
      '                                                             (defaults to on)\n'
      "    --exclude-optimization=<glob>                            A glob which will be used to exclude matching test files from the optimized bundle (e.g. 'test/integration'). Excluded files still run, as their own test suites. Can be passed multiple times.\n"
      '-j, --concurrency                                            The number of concurrent test suites run. With optimization on, the tests are also split into this many bundles. Automatically set to 1 when --platform is specified.\n'
      '                                                             (defaults to "4")\n'
      '-t, --tags                                                   Run only tests associated with the specified tags.\n'
      "    --exclude-coverage                                       One or more space-separated globs, relative to the package root, which will be used to exclude files that match from the coverage (e.g. '**/*.g.dart **/*.freezed.dart').\n"
      '-x, --exclude-tags                                           Run only tests that do not have the specified tags.\n'
      '    --min-coverage                                           Whether to enforce a minimum coverage percentage. Implicitly enables coverage collection when used alone.\n'
      '    --show-uncovered                                         Whether to show uncovered lines when coverage is below 100%. Implicitly enables coverage collection when used alone.\n'
      '    --collect-coverage-from=<imports|all>                    Whether to collect coverage from imported files only or all files.\n'
      '                                                             [imports (default), all]\n'
      '    --test-randomize-ordering-seed                           The seed to randomize the execution order of test cases within test files.\n'
      '    --update-goldens                                         Whether "matchesGoldenFile()" calls within your test methods should update the golden files.\n'
      '    --fail-fast                                              Stop running tests after the first failure.\n'
      '    --force-ansi                                             Whether to force ansi output. If not specified, it will maintain the default behavior based on stdout and stderr.\n'
      '    --dart-define=<foo=bar>                                  Additional key-value pairs that will be available as constants from the String.fromEnvironment, bool.fromEnvironment, int.fromEnvironment, and double.fromEnvironment constructors. Multiple defines can be passed by repeating "--dart-define" multiple times.\n'
      '    --dart-define-from-file=<use-define-config.json|.env>    The path of a .json or .env file containing key-value pairs that will be available as environment variables. These can be accessed using the String.fromEnvironment, bool.fromEnvironment, and int.fromEnvironment constructors. Multiple defines can be passed by repeating "--dart-define-from-file" multiple times. Entries from "--dart-define" with identical keys take precedence over entries from these files.\n'
      '    --platform=<chrome|vm|android|ios>                       The platform to run tests on. \n'
      '    --report-on=<lib/>                                       Optional file paths to report coverage information to. This should be paths relative to the current working directory. Can be passed multiple times.\n'
      '    --run-skipped                                            Run skipped tests instead of skipping them.\n'
      '    --flavor                                                 Build a custom app flavor as defined by platform-specific build setup. Supports the use of product flavors in Android Gradle scripts, and the use of custom Xcode schemes.\n'
      '    --timeout=<seconds>                                      Maximum seconds to let tests run before killing the process. Useful when tests hang due to an unbounded pumpAndSettle() call.\n'
      '    --file-reporter=<name:path>                              Enable an additional reporter writing test results to a file. Should be in the form <name>:<path> (e.g. "json:reports/tests.json").\n'
      '    --shard-index=<index>                                    The 1-based index of the shard to run. Must be used together with --total-shards. Requires optimization to be enabled. When omitted, no sharding is applied.\n'
      '    --total-shards=<count>                                   Split the test suite into this many shards and run only the one selected by --shard-index. Useful to parallelize tests across multiple CI runners. When omitted, no sharding is applied.\n'
      '\n'
      'Run "very_good help" to see global options.',
];

// A concrete class should have methods with body
// and we just want to mock this class for the test.
abstract class FlutterTestCommand {
  Future<List<int>> call({
    String cwd = '.',
    bool recursive = false,
    bool workspace = false,
    Set<String> ignore = const {},
    bool collectCoverage = false,
    bool optimizePerformance = false,
    List<String>? excludeOptimization,
    double? minCoverage,
    bool showUncovered = false,
    String? excludeFromCoverage,
    CoverageCollectionMode collectCoverageFrom = CoverageCollectionMode.imports,
    String? randomSeed,
    List<String>? arguments,
    Logger? logger,
    void Function(String)? stdout,
    void Function(String)? stderr,
    bool? forceAnsi,
    List<String>? reportOn,
    int? shardIndex,
    int? totalShards,
    int bundleCount,
    TestReporter reporter,
    int packageConcurrency,
  });
}

void main() {
  group('test', () {
    final cwd = Directory.current;
    const concurrency = '4';
    const defaultArguments = [
      '-j',
      concurrency,
      '--no-pub',
      '--suppress-analytics',
    ];

    late Logger logger;
    late bool isFlutterInstalled;
    late ArgResults argResults;
    late FlutterTestCommand flutterTest;
    late TestCommand testCommand;

    setUpAll(() {
      registerFallbackValue(CoverageCollectionMode.imports);
      registerFallbackValue(TestReporter.compact);
      registerFallbackValue(<String>{});
    });

    setUp(() {
      logger = _MockLogger();
      isFlutterInstalled = true;
      argResults = _MockArgResults();
      flutterTest = _MockFlutterTestCommand();
      testCommand = TestCommand(
        logger: logger,
        flutterInstalled: ({required logger}) async => isFlutterInstalled,
        flutterTest: flutterTest.call,
      )..argResultOverrides = argResults;
      when(
        () => flutterTest(
          cwd: any(named: 'cwd'),
          recursive: any(named: 'recursive'),
          workspace: any(named: 'workspace'),
          ignore: any(named: 'ignore'),
          collectCoverage: any(named: 'collectCoverage'),
          optimizePerformance: any(named: 'optimizePerformance'),
          excludeOptimization: any(named: 'excludeOptimization'),
          minCoverage: any(named: 'minCoverage'),
          showUncovered: any(named: 'showUncovered'),
          excludeFromCoverage: any(named: 'excludeFromCoverage'),
          collectCoverageFrom: any(named: 'collectCoverageFrom'),
          randomSeed: any(named: 'randomSeed'),
          arguments: any(named: 'arguments'),
          logger: any(named: 'logger'),
          stdout: any(named: 'stdout'),
          stderr: any(named: 'stderr'),
          forceAnsi: any(named: 'forceAnsi'),
          reportOn: any(named: 'reportOn'),
          shardIndex: any(named: 'shardIndex'),
          totalShards: any(named: 'totalShards'),
          bundleCount: any(named: 'bundleCount'),
          reporter: any(named: 'reporter'),
          packageConcurrency: any(named: 'packageConcurrency'),
        ),
      ).thenAnswer((_) async => [0]);
      when<dynamic>(() => argResults['concurrency']).thenReturn(concurrency);
      when<dynamic>(() => argResults['recursive']).thenReturn(false);
      when<dynamic>(() => argResults['workspace']).thenReturn(false);
      when<dynamic>(() => argResults['package-concurrency']).thenReturn('1');
      when<dynamic>(() => argResults['ignore']).thenReturn(<String>[]);
      when<dynamic>(() => argResults['coverage']).thenReturn(false);
      when<dynamic>(() => argResults['show-uncovered']).thenReturn(false);
      when<dynamic>(() => argResults['update-goldens']).thenReturn(false);
      when<dynamic>(() => argResults['fail-fast']).thenReturn(false);
      when<dynamic>(() => argResults['optimization']).thenReturn(true);
      when<dynamic>(() => argResults['platform']).thenReturn(null);
      when<dynamic>(() => argResults['shard-index']).thenReturn(null);
      when<dynamic>(() => argResults['total-shards']).thenReturn(null);
      when<dynamic>(() => argResults['report-on']).thenReturn(<String>[]);
      when<dynamic>(() => argResults['run-skipped']).thenReturn(false);
      when<dynamic>(() => argResults['flavor']).thenReturn(null);
      when<dynamic>(() => argResults['timeout']).thenReturn(null);
      when<dynamic>(() => argResults['file-reporter']).thenReturn(null);
      when<dynamic>(() => argResults['collect-coverage-from'])
          .thenReturn('imports');
      when(() => argResults.rest).thenReturn([]);
    });

    tearDown(() {
      Directory.current = cwd;
    });

    test(
      'help',
      withRunner((commandRunner, logger, pubUpdater, printLogs) async {
        final result = await commandRunner.run(['test', '--help']);
        expect(printLogs, equals(expectedTestUsage));
        expect(result, equals(ExitCode.success.code));

        printLogs.clear();

        final resultAbbr = await commandRunner.run(['test', '-h']);
        expect(printLogs, equals(expectedTestUsage));
        expect(resultAbbr, equals(ExitCode.success.code));
      }),
    );

    test(
      'throws pubspec not found exception '
      'when no pubspec.yaml exists',
      withRunner((commandRunner, logger, pubUpdater, printLogs) async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() {
          Directory.current = cwd;
          tempDirectory.deleteSync(recursive: true);
        });

        Directory.current = tempDirectory.path;
        final result = await commandRunner.run(['test']);
        expect(result, equals(ExitCode.noInput.code));
        verify(() {
          logger.err(any(that: contains('Could not find a pubspec.yaml in')));
        }).called(1);
      }),
    );

    test(
      'completes normally when no pubspec.yaml exists (recursive)',
      withRunner((commandRunner, logger, pubUpdater, printLogs) async {
        final tempDirectory = Directory.systemTemp.createTempSync();
        addTearDown(() {
          Directory.current = cwd;
          tempDirectory.deleteSync(recursive: true);
        });

        Directory.current = tempDirectory.path;

        Directory(path.join(Directory.current.path, 'project')).createSync();
        File(path.join(Directory.current.path, 'project', 'pubspec.yaml'))
            .createSync();

        final result = await commandRunner.run(['test', '-r']);
        expect(result, equals(ExitCode.success.code));
      }),
    );

    test('completes normally', () async {
      final result = await testCommand.run();
      expect(result, equals(ExitCode.success.code));
      verify(
        () => flutterTest(
          reporter: any(named: 'reporter'),
          optimizePerformance: true,
          arguments: defaultArguments,
          logger: logger,
          stdout: logger.write,
          stderr: logger.err,
          bundleCount: any(named: 'bundleCount'),
          packageConcurrency: any(named: 'packageConcurrency'),
        ),
      ).called(1);
    });

    test('completes normally without running tests '
        'when Flutter is not installed', () async {
      isFlutterInstalled = false;
      final result = await testCommand.run();
      expect(result, equals(ExitCode.success.code));
      verifyNever(
        () => flutterTest(
          reporter: any(named: 'reporter'),
          cwd: any(named: 'cwd'),
          recursive: any(named: 'recursive'),
          workspace: any(named: 'workspace'),
          ignore: any(named: 'ignore'),
          collectCoverage: any(named: 'collectCoverage'),
          optimizePerformance: any(named: 'optimizePerformance'),
          minCoverage: any(named: 'minCoverage'),
          showUncovered: any(named: 'showUncovered'),
          excludeFromCoverage: any(named: 'excludeFromCoverage'),
          collectCoverageFrom: any(named: 'collectCoverageFrom'),
          randomSeed: any(named: 'randomSeed'),
          arguments: any(named: 'arguments'),
          logger: any(named: 'logger'),
          stdout: any(named: 'stdout'),
          stderr: any(named: 'stderr'),
          forceAnsi: any(named: 'forceAnsi'),
          reportOn: any(named: 'reportOn'),
          bundleCount: any(named: 'bundleCount'),
          packageConcurrency: any(named: 'packageConcurrency'),
        ),
      );
    });

    group('errors', () {
      test('exits with 70 when tests do not pass', () async {
        when(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            cwd: any(named: 'cwd'),
            recursive: any(named: 'recursive'),
            workspace: any(named: 'workspace'),
            ignore: any(named: 'ignore'),
            collectCoverage: any(named: 'collectCoverage'),
            optimizePerformance: any(named: 'optimizePerformance'),
            minCoverage: any(named: 'minCoverage'),
            showUncovered: any(named: 'showUncovered'),
            excludeFromCoverage: any(named: 'excludeFromCoverage'),
            arguments: any(named: 'arguments'),
            logger: any(named: 'logger'),
            stdout: any(named: 'stdout'),
            stderr: any(named: 'stderr'),
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).thenAnswer(
          (_) async => [ExitCode.success.code, ExitCode.unavailable.code],
        );
        final result = await testCommand.run();
        expect(result, equals(ExitCode.software.code));
      });

      test('throws when exception occurs', () async {
        final exception = Exception('oops');
        when(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            cwd: any(named: 'cwd'),
            recursive: any(named: 'recursive'),
            workspace: any(named: 'workspace'),
            ignore: any(named: 'ignore'),
            collectCoverage: any(named: 'collectCoverage'),
            optimizePerformance: any(named: 'optimizePerformance'),
            minCoverage: any(named: 'minCoverage'),
            showUncovered: any(named: 'showUncovered'),
            excludeFromCoverage: any(named: 'excludeFromCoverage'),
            arguments: any(named: 'arguments'),
            logger: any(named: 'logger'),
            stdout: any(named: 'stdout'),
            stderr: any(named: 'stderr'),
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).thenThrow(exception);
        final result = await testCommand.run();
        expect(result, equals(ExitCode.unavailable.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            optimizePerformance: true,
            arguments: defaultArguments,
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
        verify(() => logger.err('$exception')).called(1);
      });

      test(
        'exits with 78 when an exclude-optimization glob is invalid',
        () async {
          const exception = InvalidOptimizationGlob('bad glob');
          when(
            () => flutterTest(
              reporter: any(named: 'reporter'),
              cwd: any(named: 'cwd'),
              recursive: any(named: 'recursive'),
              workspace: any(named: 'workspace'),
              ignore: any(named: 'ignore'),
              collectCoverage: any(named: 'collectCoverage'),
              optimizePerformance: any(named: 'optimizePerformance'),
              minCoverage: any(named: 'minCoverage'),
              showUncovered: any(named: 'showUncovered'),
              excludeFromCoverage: any(named: 'excludeFromCoverage'),
              arguments: any(named: 'arguments'),
              logger: any(named: 'logger'),
              stdout: any(named: 'stdout'),
              stderr: any(named: 'stderr'),
              bundleCount: any(named: 'bundleCount'),
              packageConcurrency: any(named: 'packageConcurrency'),
            ),
          ).thenThrow(exception);

          final result = await testCommand.run();

          expect(result, equals(ExitCode.config.code));
          verify(() => logger.err('$exception')).called(1);
        },
      );
    });

    group('arguments', () {
      test('completes normally --workspace', () async {
        when<dynamic>(() => argResults['workspace']).thenReturn(true);
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            workspace: true,
            optimizePerformance: true,
            arguments: defaultArguments,
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: 1,
          ),
        ).called(1);
      });

      test('passes --package-concurrency', () async {
        when<dynamic>(() => argResults['workspace']).thenReturn(true);
        when<dynamic>(() => argResults['package-concurrency']).thenReturn('3');
        await testCommand.run();
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            bundleCount: any(named: 'bundleCount'),
            workspace: true,
            optimizePerformance: true,
            arguments: defaultArguments,
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            packageConcurrency: 3,
          ),
        ).called(1);
      });

      test('prints only the failures with --reporter failures-only', () async {
        when<dynamic>(() => argResults['reporter']).thenReturn('failures-only');
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            packageConcurrency: any(named: 'packageConcurrency'),
            bundleCount: any(named: 'bundleCount'),
            reporter: TestReporter.failuresOnly,
            optimizePerformance: true,
            arguments: defaultArguments,
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
          ),
        ).called(1);
      });

      test('exits with usage code for --ignore alone', () async {
        when<dynamic>(() => argResults['ignore']).thenReturn(['first']);
        final result = await testCommand.run();
        expect(result, equals(ExitCode.usage.code));
        verify(() => logger.err('--ignore needs --recursive or --workspace.'))
            .called(1);
      });

      test('passes --ignore', () async {
        when<dynamic>(() => argResults['workspace']).thenReturn(true);
        when<dynamic>(() => argResults['ignore'])
            .thenReturn(['first', 'packages/second']);
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            packageConcurrency: any(named: 'packageConcurrency'),
            bundleCount: any(named: 'bundleCount'),
            workspace: true,
            ignore: {'first', 'packages/second'},
            optimizePerformance: true,
            arguments: defaultArguments,
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
          ),
        ).called(1);
      });

      test(
        'exits with usage code when targeting test files with --workspace',
        () async {
          when<dynamic>(() => argResults['workspace']).thenReturn(true);
          when(() => argResults.rest).thenReturn(['test/my_test.dart']);

          final result = await testCommand.run();

          expect(result, equals(ExitCode.usage.code));
          verify(() => logger.err(any(that: contains('--workspace'))))
              .called(1);
        },
      );

      test(
        'exits with usage code when combining --recursive and --workspace',
        () async {
          when<dynamic>(() => argResults['recursive']).thenReturn(true);
          when<dynamic>(() => argResults['workspace']).thenReturn(true);

          final result = await testCommand.run();

          expect(result, equals(ExitCode.usage.code));
          verify(
            () => logger.err('Cannot combine --recursive with --workspace.'),
          ).called(1);
        },
      );

      test('completes normally --recursive', () async {
        when<dynamic>(() => argResults['recursive']).thenReturn(true);
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            recursive: true,
            optimizePerformance: true,
            arguments: defaultArguments,
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test('completes normally --concurrency 1', () async {
        when<dynamic>(() => argResults['concurrency']).thenReturn('1');
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            packageConcurrency: any(named: 'packageConcurrency'),
            arguments: ['-j', '1', '--no-pub', '--suppress-analytics'],
            optimizePerformance: true,
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: 1,
          ),
        ).called(1);
      });

      test('splits the optimized tests into one bundle per -j', () async {
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            optimizePerformance: true,
            arguments: defaultArguments,
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: 4,
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test('completes normally --no-optimization', () async {
        when<dynamic>(() => argResults['optimization']).thenReturn(false);
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            arguments: defaultArguments,
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test('completes normally --update-goldens', () async {
        when<dynamic>(() => argResults['update-goldens']).thenReturn(true);
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            arguments: ['--update-goldens', ...defaultArguments],
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test('completes normally --fail-fast', () async {
        when<dynamic>(() => argResults['fail-fast']).thenReturn(true);
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            optimizePerformance: true,
            arguments: ['--fail-fast', ...defaultArguments],
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test('completes normally --platform chrome', () async {
        when<dynamic>(() => argResults['platform']).thenReturn('chrome');
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            arguments: [
              '--platform',
              'chrome',
              '--no-pub',
              '--suppress-analytics',
            ],
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test('disables optimization when --platform is specified', () async {
        when<dynamic>(() => argResults['platform']).thenReturn('chrome');
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            arguments: [
              '--platform',
              'chrome',
              '--no-pub',
              '--suppress-analytics',
            ],
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test('disables concurrency when --platform is specified', () async {
        when<dynamic>(() => argResults['platform']).thenReturn('chrome');
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            arguments: [
              '--platform',
              'chrome',
              '--no-pub',
              '--suppress-analytics',
            ],
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test(
        'completes normally --test-randomize-ordering-seed random',
        () async {
          when<dynamic>(() => argResults['test-randomize-ordering-seed'])
              .thenReturn('random');
          final result = await testCommand.run();
          expect(result, equals(ExitCode.success.code));
          verify(
            () => flutterTest(
              reporter: any(named: 'reporter'),
              arguments: defaultArguments,
              optimizePerformance: true,
              randomSeed: any(named: 'randomSeed', that: isNotEmpty),
              logger: logger,
              stdout: logger.write,
              stderr: logger.err,
              bundleCount: any(named: 'bundleCount'),
              packageConcurrency: any(named: 'packageConcurrency'),
            ),
          ).called(1);
        },
      );

      test(
        'completes normally --test-randomize-ordering-seed 2305182648',
        () async {
          const randomSeed = '2305182648';
          when<dynamic>(() => argResults['test-randomize-ordering-seed'])
              .thenReturn(randomSeed);
          final result = await testCommand.run();
          expect(result, equals(ExitCode.success.code));
          verify(
            () => flutterTest(
              reporter: any(named: 'reporter'),
              arguments: defaultArguments,
              randomSeed: randomSeed,
              optimizePerformance: true,
              logger: logger,
              stdout: logger.write,
              stderr: logger.err,
              bundleCount: any(named: 'bundleCount'),
              packageConcurrency: any(named: 'packageConcurrency'),
            ),
          ).called(1);
        },
      );

      test('completes normally -t test-tag', () async {
        when<dynamic>(() => argResults['tags']).thenReturn('test-tag');
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            optimizePerformance: true,
            arguments: ['-t', 'test-tag', ...defaultArguments],
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test('completes normally -x test-tag', () async {
        when<dynamic>(() => argResults['exclude-tags']).thenReturn('test-tag');
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            optimizePerformance: true,
            arguments: ['-x', 'test-tag', ...defaultArguments],
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test('completes normally --dart-define', () async {
        when<dynamic>(() => argResults['dart-define'])
            .thenReturn(['FOO=bar', 'X=42']);
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            optimizePerformance: true,
            arguments: [
              '--dart-define=FOO=bar',
              '--dart-define=X=42',
              ...defaultArguments,
            ],
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test('completes normally --dart-define-from-file', () async {
        when<dynamic>(() => argResults['dart-define-from-file'])
            .thenReturn(['defines/foo.json', 'bar.env']);
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            optimizePerformance: true,
            arguments: [
              '--dart-define-from-file=defines/foo.json',
              '--dart-define-from-file=bar.env',
              ...defaultArguments,
            ],
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test('completes normally --force-ansi', () async {
        when<dynamic>(() => argResults['force-ansi']).thenReturn(true);
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            optimizePerformance: true,
            arguments: [...defaultArguments],
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            forceAnsi: true,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test(
        '''disables optimizePerformance when rest arguement is not an option''',
        () async {
          // Reading argResults.rest inside verify() would make mocktail verify
          // that getter instead of the test runner call.
          final rest = ['my-test.dart'];
          when(() => argResults.rest).thenReturn(rest);

          final result = await testCommand.run();

          expect(result, equals(ExitCode.success.code));
          verify(
            () => flutterTest(
              reporter: any(named: 'reporter'),
              arguments: [...defaultArguments, ...rest],
              logger: logger,
              stdout: logger.write,
              stderr: logger.err,
              bundleCount: any(named: 'bundleCount'),
              packageConcurrency: any(named: 'packageConcurrency'),
            ),
          ).called(1);
        },
      );

      test(
        'exits with usage code when targeting test files with --recursive',
        () async {
          when<dynamic>(() => argResults['recursive']).thenReturn(true);
          when(() => argResults.rest).thenReturn(['test/my_test.dart']);

          final result = await testCommand.run();

          expect(result, equals(ExitCode.usage.code));
          verify(() => logger.err(any(that: contains('--recursive'))))
              .called(1);
        },
      );

      test('allows --recursive when rest arguements are all options', () async {
        when<dynamic>(() => argResults['recursive']).thenReturn(true);
        when(() => argResults.rest).thenReturn(['--track-wdiget-creation']);

        final result = await testCommand.run();

        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            recursive: true,
            optimizePerformance: true,
            arguments: [...defaultArguments, '--track-wdiget-creation'],
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test(
        'enables optimizePerformance when rest arguement is an option',
        () async {
          // Reading argResults.rest inside verify() would make mocktail verify
          // that getter instead of the test runner call.
          final rest = ['--track-wdiget-creation'];
          when(() => argResults.rest).thenReturn(rest);

          final result = await testCommand.run();

          expect(result, equals(ExitCode.success.code));
          verify(
            () => flutterTest(
              reporter: any(named: 'reporter'),
              optimizePerformance: true,
              arguments: [...defaultArguments, ...rest],
              logger: logger,
              stdout: logger.write,
              stderr: logger.err,
              bundleCount: any(named: 'bundleCount'),
              packageConcurrency: any(named: 'packageConcurrency'),
            ),
          ).called(1);
        },
      );

      test('completes normally --run-skipped', () async {
        when<dynamic>(() => argResults['run-skipped']).thenReturn(true);
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            optimizePerformance: true,
            arguments: ['--run-skipped', ...defaultArguments],
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test('completes normally --flavor development', () async {
        when<dynamic>(() => argResults['flavor']).thenReturn('development');
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            optimizePerformance: true,
            arguments: ['--flavor', 'development', ...defaultArguments],
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test('completes normally --timeout 30', () async {
        when<dynamic>(() => argResults['timeout']).thenReturn('30');
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            optimizePerformance: true,
            arguments: [...defaultArguments, '--timeout=30s'],
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test(
        'completes normally --file-reporter json:test-report.json',
        () async {
          when<dynamic>(() => argResults['file-reporter'])
              .thenReturn('json:test-report.json');
          final result = await testCommand.run();
          expect(result, equals(ExitCode.success.code));
          verify(
            () => flutterTest(
              reporter: any(named: 'reporter'),
              optimizePerformance: true,
              arguments: [
                ...defaultArguments,
                '--file-reporter=json:test-report.json',
              ],
              logger: logger,
              stdout: logger.write,
              stderr: logger.err,
              bundleCount: any(named: 'bundleCount'),
              packageConcurrency: any(named: 'packageConcurrency'),
            ),
          ).called(1);
        },
      );
    });

    group('coverage', () {
      test('completes normally --coverage', () async {
        when<dynamic>(() => argResults['coverage']).thenReturn(true);
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            collectCoverage: true,
            optimizePerformance: true,
            arguments: defaultArguments,
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test('completes normally --coverage --min-coverage 0', () async {
        when<dynamic>(() => argResults['coverage']).thenReturn(true);
        when<dynamic>(() => argResults['min-coverage']).thenReturn('0');
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            optimizePerformance: true,
            collectCoverage: true,
            arguments: defaultArguments,
            minCoverage: 0,
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test(
        'enables coverage collection when --min-coverage is supplied',
        () async {
          when<dynamic>(() => argResults['min-coverage']).thenReturn('0');
          final result = await testCommand.run();
          expect(result, equals(ExitCode.success.code));
          verify(
            () => flutterTest(
              reporter: any(named: 'reporter'),
              optimizePerformance: true,
              collectCoverage: true,
              arguments: defaultArguments,
              minCoverage: 0,
              logger: logger,
              stdout: logger.write,
              stderr: logger.err,
              bundleCount: any(named: 'bundleCount'),
              packageConcurrency: any(named: 'packageConcurrency'),
            ),
          ).called(1);
        },
      );

      test('fails when coverage not met', () async {
        when<dynamic>(() => argResults['coverage']).thenReturn(true);
        when<dynamic>(() => argResults['min-coverage']).thenReturn('100');
        const exception = MinCoverageNotMet(0, minCoverage: 100);
        when(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            cwd: any(named: 'cwd'),
            recursive: any(named: 'recursive'),
            workspace: any(named: 'workspace'),
            ignore: any(named: 'ignore'),
            collectCoverage: any(named: 'collectCoverage'),
            optimizePerformance: any(named: 'optimizePerformance'),
            minCoverage: any(named: 'minCoverage'),
            showUncovered: any(named: 'showUncovered'),
            excludeFromCoverage: any(named: 'excludeFromCoverage'),
            arguments: any(named: 'arguments'),
            logger: any(named: 'logger'),
            stdout: any(named: 'stdout'),
            stderr: any(named: 'stderr'),
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).thenThrow(exception);
        final result = await testCommand.run();
        expect(result, equals(ExitCode.software.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            optimizePerformance: true,
            collectCoverage: true,
            arguments: defaultArguments,
            minCoverage: 100,
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
        verify(
          () => logger.err('Expected coverage >= 100.00% but actual is 0.00%.'),
        ).called(1);
      });

      test('fails when coverage not met, shows uncovered lines', () async {
        when<dynamic>(() => argResults['coverage']).thenReturn(true);
        when<dynamic>(() => argResults['min-coverage']).thenReturn('100');
        when<dynamic>(() => argResults['show-uncovered']).thenReturn(true);
        const exception = MinCoverageNotMet(
          95,
          minCoverage: 100,
          uncoveredLines: {
            'lib/src/foo.dart': [10, 20, 30],
          },
          showUncovered: true,
        );
        when(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            cwd: any(named: 'cwd'),
            recursive: any(named: 'recursive'),
            workspace: any(named: 'workspace'),
            ignore: any(named: 'ignore'),
            collectCoverage: any(named: 'collectCoverage'),
            optimizePerformance: any(named: 'optimizePerformance'),
            minCoverage: any(named: 'minCoverage'),
            showUncovered: any(named: 'showUncovered'),
            excludeFromCoverage: any(named: 'excludeFromCoverage'),
            arguments: any(named: 'arguments'),
            logger: any(named: 'logger'),
            stdout: any(named: 'stdout'),
            stderr: any(named: 'stderr'),
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).thenThrow(exception);
        final result = await testCommand.run();
        expect(result, equals(ExitCode.software.code));
        verify(
          () =>
              logger.err('Expected coverage >= 100.00% but actual is 95.00%.'),
        ).called(1);
        verify(
          () => logger.err(
            'Lines not covered:\n\t- lib/src/foo.dart: 10, 20, 30',
          ),
        ).called(1);
      });

      test(
        'displays required precision see why coverage was not met',
        () async {
          when<dynamic>(() => argResults['coverage']).thenReturn(true);
          when<dynamic>(() => argResults['min-coverage']).thenReturn('100');
          const exception = MinCoverageNotMet(99.999995, minCoverage: 100);
          when(
            () => flutterTest(
              reporter: any(named: 'reporter'),
              cwd: any(named: 'cwd'),
              recursive: any(named: 'recursive'),
              workspace: any(named: 'workspace'),
              ignore: any(named: 'ignore'),
              collectCoverage: any(named: 'collectCoverage'),
              optimizePerformance: any(named: 'optimizePerformance'),
              minCoverage: any(named: 'minCoverage'),
              showUncovered: any(named: 'showUncovered'),
              excludeFromCoverage: any(named: 'excludeFromCoverage'),
              arguments: any(named: 'arguments'),
              logger: any(named: 'logger'),
              stdout: any(named: 'stdout'),
              stderr: any(named: 'stderr'),
              bundleCount: any(named: 'bundleCount'),
              packageConcurrency: any(named: 'packageConcurrency'),
            ),
          ).thenThrow(exception);
          final result = await testCommand.run();
          expect(result, equals(ExitCode.software.code));
          verify(
            () => flutterTest(
              reporter: any(named: 'reporter'),
              optimizePerformance: true,
              collectCoverage: true,
              arguments: defaultArguments,
              minCoverage: 100,
              logger: logger,
              stdout: logger.write,
              stderr: logger.err,
              bundleCount: any(named: 'bundleCount'),
              packageConcurrency: any(named: 'packageConcurrency'),
            ),
          ).called(1);
          verify(
            () => logger.err(
              'Expected coverage >= 100.000000% but actual is 99.999995%.',
            ),
          ).called(1);
        },
      );

      test(
        'exclude files from coverage when --exclude-coverage is used',
        () async {
          when<dynamic>(() => argResults['coverage']).thenReturn(true);
          when<dynamic>(() => argResults['exclude-coverage'])
              .thenReturn('*.g.dart');
          final result = await testCommand.run();
          expect(result, equals(ExitCode.success.code));
          verify(
            () => flutterTest(
              reporter: any(named: 'reporter'),
              optimizePerformance: true,
              collectCoverage: true,
              excludeFromCoverage: '*.g.dart',
              arguments: defaultArguments,
              logger: logger,
              stdout: logger.write,
              stderr: logger.err,
              bundleCount: any(named: 'bundleCount'),
              packageConcurrency: any(named: 'packageConcurrency'),
            ),
          ).called(1);
        },
      );

      test('exclude files from coverage when multiple globs are passed '
          'via --exclude-coverage', () async {
        when<dynamic>(() => argResults['coverage']).thenReturn(true);
        when<dynamic>(() => argResults['exclude-coverage'])
            .thenReturn('*.g.dart *.freezed.dart');
        final result = await testCommand.run();
        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            optimizePerformance: true,
            collectCoverage: true,
            excludeFromCoverage: '*.g.dart *.freezed.dart',
            arguments: defaultArguments,
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test(
        'enables coverage collection when --show-uncovered is supplied',
        () async {
          when<dynamic>(() => argResults['show-uncovered']).thenReturn(true);
          final result = await testCommand.run();
          expect(result, equals(ExitCode.success.code));
          verify(
            () => flutterTest(
              reporter: any(named: 'reporter'),
              optimizePerformance: true,
              collectCoverage: true,
              showUncovered: true,
              arguments: defaultArguments,
              logger: logger,
              stdout: logger.write,
              stderr: logger.err,
              bundleCount: any(named: 'bundleCount'),
              packageConcurrency: any(named: 'packageConcurrency'),
            ),
          ).called(1);
        },
      );

      test(
        'reports on a different directory when --report-on is supplied',
        () async {
          when<dynamic>(() => argResults['min-coverage']).thenReturn('0');
          when<dynamic>(() => argResults['report-on'])
              .thenReturn(<String>['routes']);
          final result = await testCommand.run();
          expect(result, equals(ExitCode.success.code));
          verify(
            () => flutterTest(
              reporter: any(named: 'reporter'),
              optimizePerformance: true,
              collectCoverage: true,
              arguments: defaultArguments,
              minCoverage: 0,
              logger: logger,
              stdout: logger.write,
              stderr: logger.err,
              reportOn: ['routes'],
              bundleCount: any(named: 'bundleCount'),
              packageConcurrency: any(named: 'packageConcurrency'),
            ),
          ).called(1);
        },
      );

      test(
        'splits space-separated paths when --report-on "lib test" is supplied',
        () async {
          when<dynamic>(() => argResults['min-coverage']).thenReturn('0');
          when<dynamic>(() => argResults['report-on'])
              .thenReturn(<String>['lib test']);
          final result = await testCommand.run();
          expect(result, equals(ExitCode.success.code));
          verify(
            () => flutterTest(
              reporter: any(named: 'reporter'),
              optimizePerformance: true,
              collectCoverage: true,
              arguments: defaultArguments,
              minCoverage: 0,
              logger: logger,
              stdout: logger.write,
              stderr: logger.err,
              reportOn: ['lib', 'test'],
              bundleCount: any(named: 'bundleCount'),
              packageConcurrency: any(named: 'packageConcurrency'),
            ),
          ).called(1);
        },
      );

      test(
        'splits comma-separated paths when --report-on "lib,test" is supplied',
        () async {
          when<dynamic>(() => argResults['min-coverage']).thenReturn('0');
          when<dynamic>(() => argResults['report-on'])
              .thenReturn(<String>['lib,test']);
          final result = await testCommand.run();
          expect(result, equals(ExitCode.success.code));
          verify(
            () => flutterTest(
              reporter: any(named: 'reporter'),
              optimizePerformance: true,
              collectCoverage: true,
              arguments: defaultArguments,
              minCoverage: 0,
              logger: logger,
              stdout: logger.write,
              stderr: logger.err,
              reportOn: ['lib', 'test'],
              bundleCount: any(named: 'bundleCount'),
              packageConcurrency: any(named: 'packageConcurrency'),
            ),
          ).called(1);
        },
      );
    });

    group('sharding', () {
      void withShards(String? index, String? total) {
        when<dynamic>(() => argResults['shard-index']).thenReturn(index);
        when<dynamic>(() => argResults['total-shards']).thenReturn(total);
      }

      test('forwards shard values to the test runner', () async {
        withShards('2', '3');

        final result = await testCommand.run();

        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            shardIndex: 2,
            totalShards: 3,
            optimizePerformance: true,
            arguments: defaultArguments,
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test('does not forward shard values when not sharding', () async {
        final result = await testCommand.run();

        expect(result, equals(ExitCode.success.code));
        verify(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            optimizePerformance: true,
            arguments: defaultArguments,
            logger: logger,
            stdout: logger.write,
            stderr: logger.err,
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        ).called(1);
      });

      test('fails when --shard-index is used without --total-shards', () async {
        withShards('1', null);

        final result = await testCommand.run();

        expect(result, equals(ExitCode.usage.code));
        verify(
          () => logger.err(
            '--shard-index and --total-shards must be used together.',
          ),
        ).called(1);
        verifyNever(
          () => flutterTest(
            reporter: any(named: 'reporter'),
            shardIndex: any(named: 'shardIndex'),
            totalShards: any(named: 'totalShards'),
            bundleCount: any(named: 'bundleCount'),
            packageConcurrency: any(named: 'packageConcurrency'),
          ),
        );
      });

      test('fails when --total-shards is used without --shard-index', () async {
        withShards(null, '3');

        final result = await testCommand.run();

        expect(result, equals(ExitCode.usage.code));
        verify(
          () => logger.err(
            '--shard-index and --total-shards must be used together.',
          ),
        ).called(1);
      });

      test('fails when --shard-index exceeds --total-shards', () async {
        withShards('4', '3');

        final result = await testCommand.run();

        expect(result, equals(ExitCode.usage.code));
        verify(
          () => logger.err(
            '--shard-index (4) must be less than or equal to '
            '--total-shards (3).',
          ),
        ).called(1);
      });

      test('fails when --shard-index is not a positive integer', () async {
        withShards('0', '3');

        final result = await testCommand.run();

        expect(result, equals(ExitCode.usage.code));
        verify(
          () => logger.err(
            '--shard-index must be a positive integer, but got "0".',
          ),
        ).called(1);
      });

      test('fails when --shard-index is not a number', () async {
        withShards('abc', '3');

        final result = await testCommand.run();

        expect(result, equals(ExitCode.usage.code));
        verify(
          () => logger.err(
            '--shard-index must be a positive integer, but got "abc".',
          ),
        ).called(1);
      });

      test('fails when --total-shards is not a positive integer', () async {
        withShards('1', '0');

        final result = await testCommand.run();

        expect(result, equals(ExitCode.usage.code));
        verify(
          () => logger.err(
            '--total-shards must be a positive integer, but got "0".',
          ),
        ).called(1);
      });

      const optimizerDisabledError =
          'Sharding requires the test optimizer, which is disabled by '
          '--no-optimization, --platform, --update-goldens or by targeting '
          'specific test files.';

      test('fails when sharding with optimization disabled', () async {
        withShards('1', '3');
        when<dynamic>(() => argResults['optimization']).thenReturn(false);

        final result = await testCommand.run();

        expect(result, equals(ExitCode.usage.code));
        verify(() => logger.err(optimizerDisabledError)).called(1);
        verifyNever(() => flutterTest(shardIndex: 1, totalShards: 3));
      });

      test('fails when sharding with --platform', () async {
        withShards('1', '3');
        when<dynamic>(() => argResults['platform']).thenReturn('chrome');

        final result = await testCommand.run();

        expect(result, equals(ExitCode.usage.code));
        verify(() => logger.err(optimizerDisabledError)).called(1);
      });

      test('fails when sharding with --update-goldens', () async {
        withShards('1', '3');
        when<dynamic>(() => argResults['update-goldens']).thenReturn(true);

        final result = await testCommand.run();

        expect(result, equals(ExitCode.usage.code));
        verify(() => logger.err(optimizerDisabledError)).called(1);
      });

      test(
        'ignores a min_coverage from very_good.yaml when sharding',
        () async {
          final tempDirectory = Directory.systemTemp.createTempSync();
          addTearDown(() {
            Directory.current = cwd;
            tempDirectory.deleteSync(recursive: true);
          });
          Directory.current = tempDirectory.path;
          File(path.join(tempDirectory.path, 'pubspec.yaml')).createSync();
          File(path.join(tempDirectory.path, 'very_good.yaml'))
              .writeAsStringSync('test:\n  min_coverage: 90\n');
          when(() => argResults.wasParsed(any())).thenReturn(false);
          withShards('1', '3');

          final result = await testCommand.run();

          expect(result, equals(ExitCode.success.code));
          verify(
            () => flutterTest(
              reporter: any(named: 'reporter'),
              shardIndex: 1,
              totalShards: 3,
              optimizePerformance: true,
              arguments: defaultArguments,
              logger: logger,
              stdout: logger.write,
              stderr: logger.err,
              bundleCount: any(named: 'bundleCount'),
              packageConcurrency: any(named: 'packageConcurrency'),
            ),
          ).called(1);
        },
      );

      test('fails when sharding is combined with --min-coverage', () async {
        withShards('1', '3');
        when<dynamic>(() => argResults['min-coverage']).thenReturn('100');

        final result = await testCommand.run();

        expect(result, equals(ExitCode.usage.code));
        verify(
          () => logger.err(
            '--min-coverage cannot be combined with sharding. Collect '
            'coverage per shard with --coverage, merge the lcov reports, '
            'then check the threshold in a separate job.',
          ),
        ).called(1);
      });
    });

    group('FlutterTestOptions.shouldOptimize', () {
      test('is true for a plain run', () {
        expect(FlutterTestOptions.parse(argResults).shouldOptimize, isTrue);
      });

      test('is false when --no-optimization was passed', () {
        when<dynamic>(() => argResults['optimization']).thenReturn(false);

        expect(FlutterTestOptions.parse(argResults).shouldOptimize, isFalse);
      });

      test('is false when specific test files are targeted', () {
        when(() => argResults.rest).thenReturn(['test/app_test.dart']);

        expect(FlutterTestOptions.parse(argResults).shouldOptimize, isFalse);
      });

      test('is true when the rest are options for the underlying runner', () {
        when(() => argResults.rest).thenReturn(['--coverage']);

        expect(FlutterTestOptions.parse(argResults).shouldOptimize, isTrue);
      });

      test('is false when --update-goldens was passed', () {
        when<dynamic>(() => argResults['update-goldens']).thenReturn(true);

        expect(FlutterTestOptions.parse(argResults).shouldOptimize, isFalse);
      });

      test('is false when a --platform was named', () {
        when<dynamic>(() => argResults['platform']).thenReturn('chrome');

        expect(FlutterTestOptions.parse(argResults).shouldOptimize, isFalse);
      });
    });

    group('very_good.yaml configuration', () {
      test(
        'fails with exit code ${ExitCode.config.code} '
        'when very_good.yaml is malformed',
        withRunner((commandRunner, logger, pubUpdater, printLogs) async {
          final tempDirectory = Directory.systemTemp.createTempSync();
          addTearDown(() {
            Directory.current = cwd;
            tempDirectory.deleteSync(recursive: true);
          });

          Directory.current = tempDirectory.path;
          File(path.join(tempDirectory.path, 'pubspec.yaml')).createSync();
          File(path.join(tempDirectory.path, 'very_good.yaml'))
              .writeAsStringSync('- not\n- a\n- map');

          final result = await commandRunner.run(['test']);
          expect(result, equals(ExitCode.config.code));
          verify(
            () => logger.err(
              any(that: contains('Could not read `very_good.yaml`')),
            ),
          ).called(1);
        }),
      );

      test('applies config value when arg was not parsed', () {
        when(() => argResults.wasParsed(any())).thenReturn(false);
        final options = FlutterTestOptions.parse(
          argResults,
          config: const VeryGoodConfig(
            test: VeryGoodTestConfig(
              minCoverage: '90',
              excludeCoverage: '**/*.g.dart',
              reportOn: ['lib/'],
              fileReporter: 'json:reports/tests.json',
            ),
          ),
        );
        expect(options.minCoverage, equals(90));
        expect(options.rawMinCoverage, isNull);
        expect(options.excludeFromCoverage, equals('**/*.g.dart'));
        expect(options.reportOn, equals(['lib/']));
        expect(options.fileReporter, equals('json:reports/tests.json'));
      });

      test('CLI argument takes precedence over config value', () {
        when(() => argResults.wasParsed(any())).thenReturn(false);
        when(() => argResults.wasParsed('min-coverage')).thenReturn(true);
        when<dynamic>(() => argResults['min-coverage']).thenReturn('50');

        final options = FlutterTestOptions.parse(
          argResults,
          config: const VeryGoodConfig(
            test: VeryGoodTestConfig(minCoverage: '90'),
          ),
        );
        expect(options.minCoverage, equals(50));
        expect(options.rawMinCoverage, equals('50'));
      });

      test('CLI --file-reporter takes precedence over config value', () {
        when(() => argResults.wasParsed(any())).thenReturn(false);
        when(() => argResults.wasParsed('file-reporter')).thenReturn(true);
        when<dynamic>(() => argResults['file-reporter'])
            .thenReturn('json:cli.json');

        final options = FlutterTestOptions.parse(
          argResults,
          config: const VeryGoodConfig(
            test: VeryGoodTestConfig(fileReporter: 'json:config.json'),
          ),
        );
        expect(options.fileReporter, equals('json:cli.json'));
      });

      test('applies optimization config values when args were not parsed', () {
        when(() => argResults.wasParsed(any())).thenReturn(false);

        final options = FlutterTestOptions.parse(
          argResults,
          config: const VeryGoodConfig(
            test: VeryGoodTestConfig(
              optimization: VeryGoodOptimizationConfig(
                enabled: false,
                exclude: ['test/integration'],
              ),
            ),
          ),
        );

        expect(options.optimizePerformance, isFalse);
        expect(options.excludeOptimization, equals(['test/integration']));
      });

      test('CLI --exclude-optimization replaces the config value', () {
        when(() => argResults.wasParsed(any())).thenReturn(false);
        when(() => argResults.wasParsed('exclude-optimization'))
            .thenReturn(true);
        when<dynamic>(() => argResults['exclude-optimization'])
            .thenReturn(['test/from_cli']);

        final options = FlutterTestOptions.parse(
          argResults,
          config: const VeryGoodConfig(
            test: VeryGoodTestConfig(
              optimization: VeryGoodOptimizationConfig(
                exclude: ['test/from_config'],
              ),
            ),
          ),
        );

        expect(options.excludeOptimization, equals(['test/from_cli']));
      });

      test('falls back to the CLI default when the parsed arg is null '
          'and the config is unset', () {
        when(() => argResults.wasParsed(any())).thenReturn(true);
        when<dynamic>(() => argResults['collect-coverage-from'])
            .thenReturn(null);

        final options = FlutterTestOptions.parse(argResults);

        expect(options.collectCoverageFrom, CoverageCollectionMode.imports);
      });
    });
  });
}
