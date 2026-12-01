import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:dart_mcp/server.dart';
import 'package:mason/mason.dart' show ExitCode, Logger;
import 'package:test/test.dart';
import 'package:very_good_cli/src/cli/cli.dart';
import 'package:very_good_cli/src/commands/packages/commands/check/commands/commands.dart';
import 'package:very_good_cli/src/mcp/runner/models/models.dart';
import 'package:very_good_cli/src/mcp/runner/tool_run.dart';

void main() {
  group(ToolRun, () {
    late StringBuffer stderrBuffer;
    late ToolRun run;

    setUp(() {
      stderrBuffer = StringBuffer();
      run = ToolRun(
        toolName: 'test',
        commandString: 'very_good test',
        directory: '/tmp/project',
        requestArguments: {'dart': true},
      );
    });

    T withStderr<T>(T Function() body) =>
        IOOverrides.runZoned(body, stderr: () => CapturingStdout(stderrBuffer));

    String textOf(CallToolResult result, [int index = 0]) =>
        (result.content[index] as TextContent).text;

    Map<String, Object?> jsonOf(CallToolResult result) =>
        jsonDecode(textOf(result)) as Map<String, Object?>;

    group('capture', () {
      test('returns the exit code of the command', () async {
        final exitCode = await run.capture((_) async => 42);
        expect(exitCode, equals(42));
      });

      test('redirects stdout and logger output into the run', () async {
        await run.capture((logger) async {
          stdout.write('\x1B[31mfrom stdout\x1B[0m\n');
          logger.info('from logger');
          return ExitCode.success.code;
        });

        final result = run.resultFor(ExitCode.success.code);
        expect(textOf(result, 1), equals('from stdout\nfrom logger'));
      });

      test('records the test run of each run apart', () async {
        final recorders = <TestRunRecorder?>[];
        Future<int> command(Logger _) async {
          recorders.add(TestRunRecorder.current);
          return ExitCode.success.code;
        }

        await run.capture(command);
        await run.capture(command);
        await ToolRun(
          toolName: 'test',
          commandString: 'very_good test',
          directory: null,
          requestArguments: null,
        ).capture(command);

        expect(recorders, everyElement(isNotNull));
        expect(recorders[0], same(recorders[1]));
        expect(recorders[0], isNot(same(recorders[2])));
      });
    });

    group('resultFor', () {
      test('returns a success result without output', () {
        final result = run.resultFor(ExitCode.success.code);

        expect(result.isError, isFalse);
        expect(result.content, hasLength(1));
        expect(textOf(result), equals('"test" completed successfully.'));
      });

      test('returns a structured failure for a non-zero exit code', () async {
        await run.capture((logger) async {
          logger.info('partial');
          return ExitCode.software.code;
        });

        final result = withStderr(() => run.resultFor(ExitCode.software.code));

        expect(result.isError, isTrue);
        expect(
          jsonOf(result),
          allOf(
            containsPair('status', 'partial_failure'),
            containsPair('failureType', 'business'),
            containsPair('reason', 'failed with exit code 70.'),
            containsPair('partialResults', 'partial'),
            containsPair('attemptedAction', {
              'tool': 'test',
              'command': 'very_good test',
              'directory': '/tmp/project',
              'arguments': {'dart': true},
            }),
          ),
        );
        expect(
          stderrBuffer.toString(),
          equals(
            '[very_good_mcp] "test" business error: '
            'failed with exit code 70. (command: very_good test)\n',
          ),
        );
      });
    });

    group('resultForError', () {
      test('maps a UsageException to a validation failure', () {
        final result = withStderr(
          () => run.resultForError(
            UsageException('bad flag', 'usage'),
            StackTrace.empty,
          ),
        );

        expect(
          jsonOf(result),
          allOf(
            containsPair('failureType', 'validation'),
            containsPair('reason', 'usage error: bad flag'),
          ),
        );
        expect(stderrBuffer.toString(), isNot(contains('Stack trace')));
      });

      test('maps an unknown exception to a business failure', () {
        final stackTrace = StackTrace.current;
        final result = withStderr(
          () => run.resultForError(Exception('boom'), stackTrace),
        );

        expect(
          jsonOf(result),
          allOf(
            containsPair('failureType', 'business'),
            containsPair('reason', 'threw an error: Exception: boom'),
          ),
        );
        expect(
          stderrBuffer.toString(),
          contains('[very_good_mcp] Stack trace: $stackTrace'),
        );
      });

      test('maps a bad input exception to a validation failure', () {
        final stackTrace = StackTrace.current;
        final result = withStderr(
          () =>
              run.resultForError(const FormatException('bad yaml'), stackTrace),
        );

        expect(
          jsonOf(result),
          allOf(
            containsPair('failureType', 'validation'),
            containsPair('reason', 'threw an error: FormatException: bad yaml'),
          ),
        );
        expect(
          stderrBuffer.toString(),
          contains('[very_good_mcp] Stack trace: $stackTrace'),
        );
      });

      test('maps an error that is not an exception to a business failure', () {
        // mason throws a StateError when a command prompts without a terminal
        // attached; it must come back as a structured failure, not escape.
        final stackTrace = StackTrace.current;
        final result = withStderr(
          () => run.resultForError(
            StateError('No terminal attached to stdout.'),
            stackTrace,
          ),
        );

        expect(result.isError, isTrue);
        expect(
          jsonOf(result),
          allOf(
            containsPair('failureType', 'business'),
            containsPair('failureReason', 'check_failed'),
            containsPair(
              'reason',
              'threw an error: Bad state: No terminal attached to stdout.',
            ),
          ),
        );
        expect(
          stderrBuffer.toString(),
          contains('[very_good_mcp] Stack trace: $stackTrace'),
        );
      });

      test('maps a network exception to a transient failure', () {
        final stackTrace = StackTrace.current;
        final result = withStderr(
          () => run.resultForError(
            const SocketException('connection refused'),
            stackTrace,
          ),
        );

        expect(jsonOf(result), containsPair('failureType', 'transient'));
        expect(
          stderrBuffer.toString(),
          contains('[very_good_mcp] Stack trace: $stackTrace'),
        );
      });
    });

    group('failureReason', () {
      String reasonOf(CallToolResult result) =>
          jsonOf(result)['failureReason']! as String;

      Future<String> reasonForTestRun({
        bool testsFailed = false,
        MinCoverageNotMet? coverageNotMet,
      }) async {
        await run.capture((_) async {
          final recorder = TestRunRecorder.current!
            ..coverageNotMet = coverageNotMet;
          if (testsFailed) {
            recorder.recordPackage(
              const TestRunResults(
                failingTests: [(file: 'a', name: 'a', error: 'a')],
              ),
            );
          }
          return ExitCode.software.code;
        });
        return withStderr<String>(
          () => reasonOf(run.resultFor(ExitCode.software.code)),
        );
      }

      const coverageNotMet = MinCoverageNotMet(50, minCoverage: 80);

      test('follows the exit code of the command', () {
        final reasons = withStderr(
          () => {
            for (final exitCode in [
              ExitCode.usage,
              ExitCode.data,
              ExitCode.noInput,
              ExitCode.config,
              ExitCode.noPerm,
              ExitCode.unavailable,
              ExitCode.software,
            ])
              exitCode.code: reasonOf(run.resultFor(exitCode.code)),
          },
        );

        expect(
          reasons,
          equals({
            ExitCode.usage.code: 'usage_error',
            ExitCode.data.code: 'invalid_input',
            ExitCode.noInput.code: 'invalid_input',
            ExitCode.config.code: 'invalid_input',
            ExitCode.noPerm.code: 'permission_denied',
            ExitCode.unavailable.code: 'tool_crash',
            ExitCode.software.code: 'check_failed',
          }),
        );
      });

      test('is test_failure when the test run recorded failing tests', () {
        expect(
          reasonForTestRun(testsFailed: true),
          completion(equals('test_failure')),
        );
      });

      test('comes with the results of the test run', () async {
        await run.capture((_) async {
          TestRunRecorder.current!.recordPackage(
            const TestRunResults(passed: 2),
          );
          return ExitCode.software.code;
        });

        final result = withStderr(() => run.resultFor(ExitCode.software.code));

        expect(
          jsonOf(result)['test'],
          equals({
            'results': {
              'passed': 2,
              'failed': 0,
              'skipped': 0,
              'durationMs': 0,
              'failingTests': <Object?>[],
            },
          }),
        );
      });

      test('comes with the unmet coverage of the test run', () async {
        await run.capture((_) async {
          TestRunRecorder.current!
            ..recordPackage(const TestRunResults(passed: 2))
            ..coverageNotMet = coverageNotMet;
          return ExitCode.software.code;
        });

        final result = withStderr(() => run.resultFor(ExitCode.software.code));

        expect(
          jsonOf(result)['test'],
          containsPair('coverage', containsPair('required', 80)),
        );
      });

      test('comes with the partial results of a timed out test run', () async {
        await run.capture((_) async {
          TestRunRecorder.current!.recordPackage(
            const TestRunResults(passed: 2),
          );
          return ExitCode.success.code;
        });

        final result = withStderr(
          () => run.resultForTimeout(const Duration(seconds: 1)),
        );

        expect(jsonOf(result), contains('test'));
      });

      test('is coverage_below_threshold when the coverage was not met', () {
        expect(
          reasonForTestRun(coverageNotMet: coverageNotMet),
          completion(equals('coverage_below_threshold')),
        );
      });

      test('prefers test_failure over coverage_below_threshold', () {
        expect(
          reasonForTestRun(testsFailed: true, coverageNotMet: coverageNotMet),
          completion(equals('test_failure')),
        );
      });

      group('license check', () {
        const bannedDependencies = {
          'foo': {'MIT'},
        };

        Future<CallToolResult> resultForLicenseCheck({
          bool banned = true,
        }) async {
          await run.capture((_) async {
            if (banned) {
              LicenseCheckRecorder.current!.recordBannedDependencies(
                bannedDependencies,
              );
            }
            return ExitCode.config.code;
          });
          return withStderr<CallToolResult>(
            () => run.resultFor(ExitCode.config.code),
          );
        }

        test('records the license check of each run apart', () async {
          final recorders = <LicenseCheckRecorder?>[];
          Future<int> command(Logger _) async {
            recorders.add(LicenseCheckRecorder.current);
            return ExitCode.success.code;
          }

          await run.capture(command);
          await run.capture(command);
          await ToolRun(
            toolName: 'packages_check_licenses',
            commandString: 'very_good packages check licenses',
            directory: null,
            requestArguments: null,
          ).capture(command);

          expect(recorders, everyElement(isNotNull));
          expect(recorders[0], same(recorders[1]));
          expect(recorders[0], isNot(same(recorders[2])));
        });

        test('is a business failure with a license_banned reason when the '
            'license check recorded banned dependencies', () async {
          final result = await resultForLicenseCheck();

          expect(
            jsonOf(result),
            allOf(
              containsPair('failureType', 'business'),
              containsPair('failureReason', 'license_banned'),
              containsPair('reason', 'failed with exit code 78.'),
              containsPair(
                'alternativeApproaches',
                ToolFailureReason.licenseBanned.alternativeApproaches,
              ),
            ),
          );
          expect(
            stderrBuffer.toString(),
            contains('[very_good_mcp] "test" business error:'),
          );
        });

        test('comes with the banned dependencies of the license check', () {
          expect(
            resultForLicenseCheck().then(jsonOf),
            completion(
              containsPair('licenses', {
                'banned': 1,
                'bannedDependencies': [
                  {
                    'package': 'foo',
                    'licenses': ['MIT'],
                  },
                ],
              }),
            ),
          );
        });

        test('is invalid_input when the license check recorded nothing', () {
          expect(
            resultForLicenseCheck(banned: false).then(jsonOf),
            completion(
              allOf(
                containsPair('failureType', 'validation'),
                containsPair('failureReason', 'invalid_input'),
                isNot(contains('licenses')),
              ),
            ),
          );
        });
      });

      test('follows the exception the command threw', () {
        final reasons = withStderr(
          () => [
            for (final error in <Object>[
              UsageException('bad flag', 'usage'),
              const FormatException('bad yaml'),
              const PathAccessException(
                '/locked',
                OSError('Permission denied', 13),
                'Cannot open file',
              ),
              const SocketException('connection refused'),
              Exception('Invalid SDK hash'),
              StateError('No terminal attached'),
            ])
              reasonOf(run.resultForError(error, StackTrace.empty)),
          ],
        );

        expect(
          reasons,
          equals([
            'usage_error',
            'invalid_input',
            'permission_denied',
            'tool_crash',
            'check_failed',
            'check_failed',
          ]),
        );
      });

      test('is timeout for a run that exceeded its budget', () {
        expect(
          withStderr(
            () => reasonOf(run.resultForTimeout(const Duration(seconds: 1))),
          ),
          equals('timeout'),
        );
      });
    });

    group('resultForTimeout', () {
      test('builds a timeout failure that names the budget', () {
        final result = withStderr(
          () => run.resultForTimeout(const Duration(seconds: 30)),
        );

        expect(result.isError, isTrue);
        expect(
          jsonOf(result),
          allOf(
            containsPair('failureType', 'timeout'),
            containsPair('reason', 'timed out after 30 seconds.'),
          ),
        );
        expect(
          stderrBuffer.toString(),
          contains(
            '[very_good_mcp] "test" timeout error: '
            'timed out after 30 seconds.',
          ),
        );
      });

      test('includes captured output as partialResults when any', () async {
        await run.capture((logger) async {
          logger.info('started a long task');
          return ExitCode.success.code;
        });

        final result = withStderr(
          () => run.resultForTimeout(const Duration(seconds: 5)),
        );

        expect(
          jsonOf(result),
          allOf(
            containsPair('status', 'partial_failure'),
            containsPair('failureType', 'timeout'),
            containsPair('partialResults', contains('started a long task')),
          ),
        );
      });
    });
  });

  group(CapturingStdout, () {
    late StringBuffer buffer;
    late CapturingStdout capturing;

    setUp(() {
      buffer = StringBuffer();
      capturing = CapturingStdout(buffer);
    });

    test('write/writeln/writeAll/writeCharCode append to the buffer', () {
      capturing
        ..write('a')
        ..write(null)
        ..writeln('b')
        ..writeln()
        ..writeAll(['c', 'd'], '-')
        ..writeCharCode(0x65); // 'e'
      expect(buffer.toString(), equals('anullb\n\nc-de'));
    });

    test('add decodes bytes with the current encoding', () {
      capturing.add(utf8.encode('héllo'));
      expect(buffer.toString(), equals('héllo'));
    });

    test('add falls back to char codes on malformed bytes', () {
      capturing.add([0xff, 0xfe]);
      expect(buffer.toString(), equals(String.fromCharCodes([0xff, 0xfe])));
    });

    test('addStream forwards all chunks', () async {
      await capturing.addStream(
        Stream.fromIterable([utf8.encode('x'), utf8.encode('y')]),
      );
      expect(buffer.toString(), equals('xy'));
    });

    test('reports no terminal and tolerates sink lifecycle calls', () async {
      expect(capturing.hasTerminal, isFalse);
      expect(capturing.supportsAnsiEscapes, isFalse);
      expect(capturing.nonBlocking, same(capturing));
      expect(capturing.encoding, equals(utf8));
      expect(capturing.lineTerminator, equals('\n'));
      expect(() => capturing.terminalColumns, throwsA(isA<StdoutException>()));
      expect(() => capturing.terminalLines, throwsA(isA<StdoutException>()));
      capturing.addError('ignored');
      await expectLater(capturing.flush(), completes);
      await expectLater(capturing.close(), completes);
      await expectLater(capturing.done, completes);
    });
  });

  group(sanitizeCommandOutput, () {
    test('strips ANSI escape sequences', () {
      expect(
        sanitizeCommandOutput('\x1B[31mred\x1B[0m and \x1B[1mbold\x1B[0m'),
        equals('red and bold'),
      );
    });

    test('normalizes CRLF to LF', () {
      expect(sanitizeCommandOutput('a\r\nb\r\nc'), equals('a\nb\nc'));
    });

    test('collapses carriage-return redraws to the settled text', () {
      // A spinner redrawing one line in place: erase + rewrite per tick.
      expect(
        sanitizeCommandOutput(
          '\r\x1B[2K00:01 +1\r\x1B[2K00:02 +5\r\x1B[2KAll tests passed!',
        ),
        equals('All tests passed!'),
      );
    });

    test('preserves genuine newlines while collapsing redraws per line', () {
      expect(
        sanitizeCommandOutput('compiling...\rdone\nAll tests passed!'),
        equals('done\nAll tests passed!'),
      );
    });

    test('trims trailing padding left by line erases', () {
      expect(sanitizeCommandOutput('result      '), equals('result'));
    });

    test('leaves plain multi-line output untouched', () {
      expect(sanitizeCommandOutput('line 1\nline 2'), equals('line 1\nline 2'));
    });
  });
}
