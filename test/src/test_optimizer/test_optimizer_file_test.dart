import 'package:test/test.dart';
import 'package:very_good_cli/src/test_optimizer/test_optimizer_file.dart';
import 'package:very_good_cli/src/test_optimizer/test_plan.dart';

void main() {
  group(renderTestOptimizer, () {
    const tests = <BundledTest>[
      (
        path: 'app/app_test.dart',
        identifier: '_a',
        groupArguments: ", tags: ['slow']",
      ),
      (path: 'main_test.dart', identifier: '_b', groupArguments: ''),
    ];

    test('imports the Dart test package for a Dart package', () {
      final source = renderTestOptimizer(isFlutter: false, tests: tests);

      expect(source, contains("import 'package:test/test.dart';"));
      expect(source, isNot(contains('flutter_test')));
    });

    test('imports every test under its identifier', () {
      final source = renderTestOptimizer(isFlutter: false, tests: tests);

      expect(source, contains("import 'app/app_test.dart' as _a;"));
      expect(source, contains("import 'main_test.dart' as _b;"));
    });

    test('runs every test in a group with its arguments', () {
      final source = renderTestOptimizer(isFlutter: false, tests: tests);

      expect(
        source,
        contains(
          "  group('app/app_test.dart', () { _a.main(); }, tags: ['slow']);",
        ),
      );
      expect(source, contains("  group('main_test.dart', () { _b.main(); });"));
    });

    test('leaves out the golden comparator for a Dart package', () {
      final source = renderTestOptimizer(isFlutter: false, tests: tests);

      expect(source, isNot(contains('GoldenFileComparator')));
    });

    test('imports Flutter test with its own group for a Flutter package', () {
      final source = renderTestOptimizer(isFlutter: true, tests: tests);

      expect(
        source,
        contains("import 'package:flutter_test/flutter_test.dart' hide group;"),
      );
      expect(
        source,
        contains("import 'package:test_api/scaffolding.dart' show group;"),
      );
    });

    test('wraps the golden comparator for a Flutter package', () {
      final source = renderTestOptimizer(isFlutter: true, tests: tests);

      expect(
        source,
        contains(
          'goldenFileComparator = _TestOptimizationAwareGoldenFileComparator(',
        ),
      );
      expect(
        source,
        contains(
          'class _TestOptimizationAwareGoldenFileComparator '
          'extends GoldenFileComparator',
        ),
      );
    });

    test('renders an empty main when there are no tests', () {
      final source = renderTestOptimizer(isFlutter: false, tests: const []);

      expect(source, contains('void main() {\n}'));
      expect(source, isNot(contains('group(')));
    });
  });
}
