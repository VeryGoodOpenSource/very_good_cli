import 'package:mason/mason.dart';
import 'package:test/test.dart';

import '../../../helpers/command_helper.dart';

const _expectedPackagesUsage = [
  '''
Command for managing packages.

Usage: very_good packages <subcommand> [arguments]
-h, --help    Print this usage information.

Available subcommands:
  check   Perform checks in a Dart or Flutter project.
  get     Get packages in a Dart or Flutter project.

Run "very_good help" to see global options.''',
];

void main() {
  group('packages', () {
    test(
      'help',
      withRunner((commandRunner, logger, pubUpdater, printLogs) async {
        final result = await commandRunner.run(['packages', '--help']);
        expect(printLogs, equals(_expectedPackagesUsage));
        expect(result, equals(ExitCode.success.code));

        printLogs.clear();

        final resultAbbr = await commandRunner.run(['packages', '-h']);
        expect(printLogs, equals(_expectedPackagesUsage));
        expect(resultAbbr, equals(ExitCode.success.code));
      }),
    );
  });
}
