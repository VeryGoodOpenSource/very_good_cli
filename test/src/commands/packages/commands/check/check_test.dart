import 'dart:collection';

import 'package:mason_logger/mason_logger.dart';
import 'package:test/test.dart';
import 'package:very_good_cli/src/commands/packages/commands/check/check.dart';

import '../../../../../helpers/helpers.dart';

const _expectedPackagesCheckUsage = [
  '''
Perform checks in a Dart or Flutter project.

Usage: very_good packages check <subcommand> [arguments]
-h, --help    Print this usage information.

Available subcommands:
  licenses   Check packages' licenses in a Dart or Flutter project.

Run "very_good help" to see global options.''',
];

void main() {
  group('packages check licenses', () {
    final commandArguments = UnmodifiableListView(['packages', 'check']);

    test(
      'help',
      withRunner((commandRunner, logger, pubUpdater, printLogs) async {
        final result = await commandRunner.run([...commandArguments, '--help']);
        expect(printLogs, equals(_expectedPackagesCheckUsage));
        expect(result, equals(ExitCode.success.code));

        printLogs.clear();

        final resultAbbr = await commandRunner.run([...commandArguments, '-h']);
        expect(printLogs, equals(_expectedPackagesCheckUsage));
        expect(resultAbbr, equals(ExitCode.success.code));
      }),
    );

    test('is not hidden', () {
      final command = PackagesCheckCommand();
      expect(command.hidden, isFalse);
    });
  });
}
