import 'package:very_good_cli/src/test_optimizer/test_plan.dart';

/// The source of the bundle that imports every test in [tests] and runs each
/// one in a `group`, so that they share a single test suite.
String renderTestOptimizer({
  required bool isFlutter,
  required List<BundledTest> tests,
}) {
  final buffer = StringBuffer()
    ..writeln('// GENERATED CODE - DO NOT MODIFY BY HAND')
    ..writeln('// Consider adding this file to your .gitignore.')
    ..writeln()
    ..writeln(
      isFlutter
          ? """
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart' hide group;
import 'package:test_api/scaffolding.dart' show group;
"""
          : "import 'package:test/test.dart';",
    )
    ..writeln();

  for (final test in tests) {
    buffer.writeln("import '${test.path}' as ${test.identifier};");
  }

  buffer
    ..writeln()
    ..writeln('void main() {');
  if (isFlutter) {
    buffer.writeln(
      '  goldenFileComparator = _TestOptimizationAwareGoldenFileComparator(\n'
      '    goldenFileComparator as LocalFileComparator,\n'
      '  );',
    );
  }
  for (final test in tests) {
    buffer.writeln(
      "  group('${test.path}', () { ${test.identifier}.main(); }"
      '${test.groupArguments});',
    );
  }
  buffer.writeln('}');
  if (isFlutter) {
    buffer
      ..writeln()
      ..write(_goldenFileComparator);
  }

  return buffer.toString();
}

const _goldenFileComparator = '''
class _TestOptimizationAwareGoldenFileComparator extends GoldenFileComparator {
  final List<String> goldenFilePaths;
  final LocalFileComparator previousGoldenFileComparator;

  _TestOptimizationAwareGoldenFileComparator(this.previousGoldenFileComparator)
      : goldenFilePaths = _goldenFilePaths;

  static List<String> get _goldenFilePaths =>
      Directory.fromUri((goldenFileComparator as LocalFileComparator).basedir)
          .listSync(recursive: true, followLinks: true)
          .whereType<File>()
          .map((file) => file.path)
          .where((path) => path.endsWith('.png'))
          .toList();
  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden)  => previousGoldenFileComparator.compare(imageBytes, golden);

  @override
  Uri getTestUri(Uri key, int? version) {
    final keyString = key.toFilePath();
    return Uri.parse(goldenFilePaths
        .singleWhere((goldenFilePath) => goldenFilePath.endsWith(keyString)));
  }

  @override
  Future<void> update(Uri golden, Uint8List imageBytes) => previousGoldenFileComparator.update(golden, imageBytes);

}
''';
