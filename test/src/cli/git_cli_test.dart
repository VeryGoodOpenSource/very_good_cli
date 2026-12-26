import 'package:mason/mason.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';
import 'package:universal_io/io.dart';
import 'package:very_good_cli/src/cli/cli.dart';

class _TestProcess {
  Future<ProcessResult> run(
    String command,
    List<String> args, {
    bool runInShell = true,
    String? workingDirectory,
  }) {
    throw UnimplementedError();
  }
}

class _MockProcess extends Mock implements _TestProcess;

class _MockLogger extends Mock implements Logger;

class _MockProgress extends Mock implements Progress;

void main() {
  final successProcessResult = ProcessResult(42, ExitCode.success.code, '', '');
  final softwareErrorProcessResult = ProcessResult(
    42,
    ExitCode.software.code,
    '',
    '',
  );

  group('Git', () {
    late _TestProcess process;
    late Logger logger;
    late Progress progress;

    setUp(() {
      logger = _MockLogger();
      progress = _MockProgress();
      when(() => logger.progress(any())).thenReturn(progress);

      process = _MockProcess();
      when(
        () => process.run(
          any(),
          any(),
          runInShell: any(named: 'runInShell'),
          workingDirectory: any(named: 'workingDirectory'),
        ),
      ).thenAnswer((_) async => successProcessResult);
    });

    group('reachable', () {
      test('completes for a reachable remote', () async {
        await ProcessOverrides.runZoned(() async {
          await expectLater(
            Git.reachable(
              Uri.parse('https://github.com/org/repo'),
              logger: logger,
            ),
            completes,
          );
        }, runProcess: process.run);
      });

      test('passes --get-url to respect insteadOf overrides', () async {
        final remote = Uri.parse('https://github.com/org/repo');
        await ProcessOverrides.runZoned(() async {
          await Git.reachable(remote, logger: logger);
        }, runProcess: process.run);

        verify(
          () => process.run(
            'git',
            ['ls-remote', '--get-url', '$remote', '--exit-code'],
            runInShell: any(named: 'runInShell'),
            workingDirectory: any(named: 'workingDirectory'),
          ),
        ).called(1);
      });

      test(
        'throws UnreachableGitDependency for an unreachable remote',
        () async {
          when(
            () => process.run(
              any(),
              any(),
              runInShell: any(named: 'runInShell'),
              workingDirectory: any(named: 'workingDirectory'),
            ),
          ).thenAnswer((_) async => softwareErrorProcessResult);

          await ProcessOverrides.runZoned(() async {
            await expectLater(
              Git.reachable(
                Uri.parse('https://github.com/org/repo'),
                logger: logger,
              ),
              throwsA(isA<UnreachableGitDependency>()),
            );
          }, runProcess: process.run);
        },
      );
    });

    group('changedFiles', () {
      test('returns the changed file paths', () async {
        when(
          () => process.run(
            any(),
            any(),
            runInShell: any(named: 'runInShell'),
            workingDirectory: any(named: 'workingDirectory'),
          ),
        ).thenAnswer(
          (_) async => ProcessResult(
            42,
            ExitCode.success.code,
            'packages/a/lib/a.dart\npackages/b/pubspec.yaml\n',
            '',
          ),
        );

        final files = await ProcessOverrides.runZoned(
          () => Git.changedFiles(
            base: 'origin/main',
            head: 'HEAD',
            cwd: 'repo',
            logger: logger,
          ),
          runProcess: process.run,
        );

        expect(
          files,
          equals(['packages/a/lib/a.dart', 'packages/b/pubspec.yaml']),
        );
        verify(
          () => process.run(
            'git',
            ['diff', '--name-only', 'origin/main...HEAD'],
            runInShell: any(named: 'runInShell'),
            workingDirectory: 'repo',
          ),
        ).called(1);
      });

      test('returns an empty list when nothing changed', () async {
        final files = await ProcessOverrides.runZoned(
          () => Git.changedFiles(
            base: 'origin/main',
            head: 'HEAD',
            cwd: 'repo',
            logger: logger,
          ),
          runProcess: process.run,
        );

        expect(files, isEmpty);
      });
    });

    group('resolveCommit', () {
      test('returns the commit SHA for a valid ref', () async {
        when(
          () => process.run(
            any(),
            any(),
            runInShell: any(named: 'runInShell'),
            workingDirectory: any(named: 'workingDirectory'),
          ),
        ).thenAnswer(
          (_) async =>
              ProcessResult(42, ExitCode.success.code, 'abc1234\n', ''),
        );

        final sha = await ProcessOverrides.runZoned(
          () => Git.resolveCommit('origin/main', cwd: 'repo', logger: logger),
          runProcess: process.run,
        );

        expect(sha, equals('abc1234'));
        verify(
          () => process.run(
            'git',
            ['rev-parse', '--verify', '--quiet', 'origin/main^{commit}'],
            runInShell: false,
            workingDirectory: 'repo',
          ),
        ).called(1);
      });

      test('returns null when the ref names no commit', () async {
        when(
          () => process.run(
            any(),
            any(),
            runInShell: any(named: 'runInShell'),
            workingDirectory: any(named: 'workingDirectory'),
          ),
        ).thenAnswer((_) async => softwareErrorProcessResult);

        final sha = await ProcessOverrides.runZoned(
          () => Git.resolveCommit('missing', cwd: 'repo', logger: logger),
          runProcess: process.run,
        );

        expect(sha, isNull);
      });
    });

    group('UnreachableGitDependency', () {
      test('has correct toString override', () {
        final remote = Uri.parse('https://github.com/org/repo');
        final exception = UnreachableGitDependency(remote: remote);
        expect(
          exception.toString(),
          equals('''
$remote is unreachable.
Make sure the remote exists and you have the correct access rights.'''),
        );
      });
    });
  });
}
