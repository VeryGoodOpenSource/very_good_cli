part of 'cli.dart';

/// The file name of the test optimizer's generated bundle, as the test runner
/// reports it in a load failure.
const _optimizerBundleName = '.test_optimizer.dart';

/// Prints the progress of a test run as its [TestEvent]s arrive, and keeps
/// the tally of passing, skipped and failing tests the summary is made of.
class _TestEventReporter({
  required final void Function(String) stdout,
  required final void Function(String) stderr,
  required final TestOptimization optimization,
  required final String cwd,
  required final TestReporter reporter,
}) {
  final _suites = <int, TestSuite>{};
  final _groups = <int, TestGroup>{};
  final _tests = <int, Test>{};
  final _failedTestErrorMessages = <String, List<String>>{};

  /// Output of each test, shown only if it fails.
  final _heldMessages = <int, List<void Function()>>{};

  /// Failing tests, keyed by the runner's `testID` so a test that emits more
  /// than one error is counted and listed once with its first error.
  final _failingTestsById = <int, FailingTest>{};

  bool get showsProgress => reporter.showsProgress;

  var _successCount = 0;
  var _skipCount = 0;
  var _durationMs = 0;
  int? _exitCode;

  /// An immutable snapshot of what this reporter recorded during the run.
  TestRunResults get results => TestRunResults(
    passed: _successCount,
    skipped: _skipCount,
    durationMs: _durationMs,
    failingTests: List.unmodifiable(_failingTestsById.values),
  );

  /// Whether the test process exited successfully.
  ///
  /// A run that was interrupted before the test process exited is not.
  bool get exitedSuccessfully => _exitCode == ExitCode.success.code;

  /// Whether the test process exited with the "no tests ran" exit code,
  /// which happens when every test was filtered out, for example by
  /// `--exclude-tags`. A run that did not reach the test process is not.
  bool get exitedWithoutRunningAnyTest => _exitCode == _noTestsRanExitCode;

  void report(TestEvent event) {
    switch (event) {
      case SuiteTestEvent(:final suite):
        _suites[suite.id] = suite;
      case GroupTestEvent(:final group):
        _groups[group.id] = group;
      case TestStartEvent(:final test):
        _tests[test.id] = test;
      case MessageTestEvent():
        _reportMessage(event);
      case ErrorTestEvent():
        _reportError(event);
      case TestDoneEvent():
        _reportTestDone(event);
      case DoneTestEvent():
        _reportDone(event);
      case ExitTestEvent():
        _exitCode = event.exitCode;
    }
  }

  void _reportMessage(MessageTestEvent event) {
    final message = event.message;
    final void Function() emit;
    if (message.startsWith('Skip:')) {
      emit = () => stdout('$_clearLine${lightYellow.wrap(message)}\n');
    } else if (message.contains('EXCEPTION')) {
      emit = () => stderr('$_clearLine$message');
    } else {
      emit = () => stdout('$_clearLine$message\n');
    }

    if (showsProgress) {
      emit();
    } else {
      _heldMessages.putIfAbsent(event.testID, () => []).add(emit);
    }
  }

  void _reportError(ErrorTestEvent event) {
    _heldMessages.remove(event.testID)?.forEach((emit) => emit());
    stderr('$_clearLine${event.error}');

    if (event.stackTrace.trim().isNotEmpty) {
      stderr('$_clearLine${event.stackTrace}');
    }

    final report = _resolveReport(event.testID);
    final prefix = event.isFailure ? '[FAILED]' : '[ERROR]';

    _failingTestsById.putIfAbsent(
      event.testID,
      () => (
        file: _relativizeReportPath(report.path),
        name: report.name,
        error: _summarize(event.error),
      ),
    );
    final relativeTestPath = p.relative(report.path, from: cwd);
    _failedTestErrorMessages[relativeTestPath] = [
      ...?_failedTestErrorMessages[relativeTestPath],
      '$prefix ${report.name}',
    ];
  }

  /// The path reported by the runner, resolved against the package [cwd] and
  /// expressed relative to the current working directory so paths in a
  /// recursive run keep their package prefix.
  ///
  /// A load failure in an optimized run points at the generated optimizer
  /// bundle, which is deleted once the run ends. The bundle's own `test`
  /// directory is reported instead so the path still names a file that exists.
  String _relativizeReportPath(String path) {
    final resolved = p.relative(p.join(cwd, path));
    final basename = p.basename(resolved);
    if (basename == _optimizerBundleName) {
      return p.dirname(resolved);
    }
    return resolved;
  }

  void _reportTestDone(TestDoneEvent event) {
    if (event.hidden) return;

    _heldMessages.remove(event.testID);
    final (:path, :name) = _resolveReport(event.testID);
    _tallyResult(event, testPath: path, testName: name);
    if (!showsProgress) return;

    final timeElapsed = Duration(milliseconds: event.time).formatted();
    final stats = _stats();
    final truncatedTestName = name.toSingleLine().truncated(
      _lineLength - (timeElapsed.length + stats.length + 2),
    );
    stdout('''$_clearLine$timeElapsed $stats: $truncatedTestName''');
  }

  void _tallyResult(
    TestDoneEvent event, {
    required String testPath,
    required String testName,
  }) {
    if (event.skipped) {
      if (showsProgress) {
        stdout(
          '''$_clearLine${lightYellow.wrap('$testName $testPath (SKIPPED)')}\n''',
        );
      }
      _skipCount++;
    } else if (event.result == TestResult.success) {
      _successCount++;
    } else {
      stderr(
        '$_clearLine$testName $testPath (FAILED)${reporter.failureLineEnd}',
      );
    }
  }

  void _reportDone(DoneTestEvent event) {
    _durationMs += event.time;
    final timeElapsed = Duration(milliseconds: event.time).formatted();
    final stats = _stats();
    final success = event.success ?? false;
    final summary = success
        ? lightGreen.wrap('All tests passed!')!
        : lightRed.wrap('Some tests failed.')!;

    stdout('$_clearLine${darkGray.wrap(timeElapsed)} $stats: $summary\n');

    if (success) return;

    assert(
      _failedTestErrorMessages.isNotEmpty,
      'Invalid state: test event report as failed '
      'but no failed tests were gathered',
    );
    stderr(_failingTestsSummary());
  }

  String _failingTestsSummary() {
    final title = styleBold.wrap('Failing Tests:');

    final lines = StringBuffer('$_clearLine$title\n');
    for (final MapEntry(key: testPath, value: errorMessages)
        in _failedTestErrorMessages.entries) {
      lines.writeln('$_clearLine - $testPath ');

      for (final errorMessage in errorMessages) {
        lines.writeln('$_clearLine \t- $errorMessage');
      }
    }

    return lines.toString();
  }

  /// The file and name [testID] is reported under, once the bundling of the
  /// test optimizer is undone.
  ({String path, String name}) _resolveReport(int testID) {
    final test = _tests[testID]!;
    final suite = _suites[test.suiteID]!;

    return optimization.resolveReport(
      suitePath: suite.path!,
      testName: test.name,
      groupName: _topGroupName(test, _groups),
    );
  }

  String _stats() {
    final passingTests = _successCount.formatSuccess();
    final failingTests = _failedTestErrorMessages.values
        .expand((e) => e)
        .length
        .formatFailure();
    final skippedTests = _skipCount.formatSkipped();
    final result = [passingTests, failingTests, skippedTests]
      ..removeWhere((element) => element.isEmpty);
    return result.join(' ');
  }
}

/// The longest [_summarize] keeps an error to.
const _maxErrorSummaryLength = 200;

/// Collapses [error] into a single line of at most [_maxErrorSummaryLength]
/// characters.
String _summarize(String error) {
  final summary = error
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .join(' ');
  return summary.length <= _maxErrorSummaryLength
      ? summary
      : '${summary.substring(0, _maxErrorSummaryLength - 1)}…';
}

/// The name of the outermost non-empty group [test] belongs to.
///
/// For a test running inside the optimized bundle this is the path of the file
/// it was written in, relative to `test`, which is what
/// [TestOptimization.resolveReport] needs to undo the bundling.
String? _topGroupName(Test test, Map<int, TestGroup> groups) => test.groupIDs
    .map((groupID) => groups[groupID]?.name)
    .firstWhereOrNull((groupName) => groupName?.isNotEmpty ?? false);

final int _lineLength = () {
  try {
    return stdout.terminalColumns;
  } on StdoutException {
    return 80;
  }
}();

/// Clears the current terminal line and moves the cursor to its start.
const _clearLine = '\u001B[2K\r';

// The extension is intended to be unnamed, but it's not possible due to
// an issue with Dart SDK 2.18.0.
//
// Once the min Dart SDK is bumped, this extension can be unnamed again.
extension _TestEvent on TestEvent {
  bool shouldCancelTimer() {
    final event = this;
    if (event is MessageTestEvent) return true;
    if (event is ErrorTestEvent) return true;
    if (event is DoneTestEvent) return true;
    if (event is TestDoneEvent) return !event.hidden;
    return false;
  }
}

extension on Duration {
  String formatted() {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final twoDigitMinutes = twoDigits(inMinutes.remainder(60));
    final twoDigitSeconds = twoDigits(inSeconds.remainder(60));
    return darkGray.wrap('$twoDigitMinutes:$twoDigitSeconds')!;
  }
}

extension on int {
  String formatSuccess() {
    return this > 0 ? lightGreen.wrap('+$this')! : '';
  }

  String formatFailure() {
    return this > 0 ? lightRed.wrap('-$this')! : '';
  }

  String formatSkipped() {
    return this > 0 ? lightYellow.wrap('~$this')! : '';
  }
}

extension on String {
  String truncated(int maxLength) {
    if (length <= maxLength) return this;
    final truncated = substring(length - maxLength, length).trim();
    return '...$truncated';
  }

  String toSingleLine() {
    return replaceAll('\n', '').replaceAll(RegExp(r'\s\s+'), ' ');
  }
}
