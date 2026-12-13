import 'package:mason/mason.dart';
import 'package:test/test.dart';

import '../../../helpers/command_helper.dart';

const _expectedDartUsage = [
  '''
Command for running dart related commands.

Usage: very_good dart <subcommand> [arguments]
-h, --help    Print this usage information.

Available subcommands:
  test   Run tests in a Dart project.

Run "very_good help" to see global options.''',
];

void main() {
  group('dart', () {
    test(
      'help',
      withRunner((commandRunner, logger, pubUpdater, printLogs) async {
        final result = await commandRunner.run(['dart', '--help']);
        expect(printLogs, equals(_expectedDartUsage));
        expect(result, equals(ExitCode.success.code));

        printLogs.clear();

        final resultAbbr = await commandRunner.run(['dart', '-h']);
        expect(printLogs, equals(_expectedDartUsage));
        expect(resultAbbr, equals(ExitCode.success.code));
      }),
    );
  });
}
