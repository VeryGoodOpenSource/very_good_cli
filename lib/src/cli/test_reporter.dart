part of 'cli.dart';

/// How `very_good test` prints the results of a run.
enum TestReporter(final String cliName, final String description) {
  /// Shows every test on a single, continuously updated line.
  compact('compact', 'A single line, updated continuously.'),

  /// Shows only the failing tests.
  failuresOnly(
    'failures-only',
    'Only the failing tests, with no output for the passing ones.',
  );

  /// The reporter named [cliName], or [compact] if there is none.
  static TestReporter parse(String? cliName) => values.firstWhere(
    (reporter) => reporter.cliName == cliName,
    orElse: () => compact,
  );

  /// Whether passing and skipped tests are shown.
  bool get showsProgress => switch (this) {
    compact => true,
    failuresOnly => false,
  };

  /// What ends the line of a failed test. Without progress, the blank line
  /// separates one failure from the output of the next.
  String get failureLineEnd => switch (this) {
    compact => '',
    failuresOnly => '\n',
  };
}
