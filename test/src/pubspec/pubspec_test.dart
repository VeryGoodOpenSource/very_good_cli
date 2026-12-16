import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:test/test.dart';
import 'package:very_good_cli/src/pubspec/pubspec.dart';

void main() {
  group(PubspecDependencyType, () {
    group('parse', () {
      test('parses successfully `direct main`', () {
        expect(
          PubspecDependencyType.parse('direct main'),
          equals(PubspecDependencyType.directMain),
        );
      });

      test('parses successfully `direct dev`', () {
        expect(
          PubspecDependencyType.parse('direct dev'),
          equals(PubspecDependencyType.directDev),
        );
      });

      test('parses successfully `direct overridden`', () {
        expect(
          PubspecDependencyType.parse('direct overridden'),
          equals(PubspecDependencyType.directOverridden),
        );
      });

      test('parses successfully `transitive`', () {
        expect(
          PubspecDependencyType.parse('transitive'),
          equals(PubspecDependencyType.transitive),
        );
      });

      test('throws a $ArgumentError when type is invalid', () {
        expect(
          () => PubspecDependencyType.parse('invalid'),
          throwsA(isA<ArgumentError>()),
        );
      });
    });

    test('optionName matches the --dependency-type option values', () {
      expect(
        {
          for (final type in PubspecDependencyType.values)
            type: type.optionName,
        },
        equals({
          PubspecDependencyType.directMain: 'direct-main',
          PubspecDependencyType.directDev: 'direct-dev',
          PubspecDependencyType.transitive: 'transitive',
          PubspecDependencyType.directOverridden: 'direct-overridden',
        }),
      );
    });
  });

  group('tryParsePubspec', () {
    late Directory tempDirectory;

    setUp(() {
      tempDirectory = Directory.systemTemp.createTempSync();
      addTearDown(() => tempDirectory.deleteSync(recursive: true));
    });

    File pubspecFile(String content) {
      return File(path.join(tempDirectory.path, 'pubspec.yaml'))
        ..writeAsStringSync(content);
    }

    test('returns null when the file does not exist', () {
      final file = File(path.join(tempDirectory.path, 'pubspec.yaml'));

      expect(tryParsePubspec(file), isNull);
    });

    test('returns null when the content cannot be parsed', () {
      final file = pubspecFile('{{{ not valid yaml');

      expect(tryParsePubspec(file), isNull);
    });

    test('returns null when the document is not a map', () {
      final file = pubspecFile('- one\n- two\n');

      expect(tryParsePubspec(file), isNull);
    });

    test('returns null when a top-level key is not a string', () {
      final file = pubspecFile('1: value\nname: example\n');

      expect(tryParsePubspec(file), isNull);
    });

    test('returns null when a field has the wrong type', () {
      final file = pubspecFile('name: 1\nenvironment:\n  sdk: ^3.11.0\n');

      expect(tryParsePubspec(file), isNull);
    });

    test('returns null when the bytes are not valid UTF-8', () {
      final file = File(path.join(tempDirectory.path, 'pubspec.yaml'))
        ..writeAsBytesSync(const [0xff, 0xfe, 0x00]);

      expect(tryParsePubspec(file), isNull);
    });

    test('returns null when the file cannot be read', () {
      final file = pubspecFile('name: example\n');
      final chmod = Process.runSync('chmod', ['000', file.path]);
      addTearDown(() => Process.runSync('chmod', ['644', file.path]));
      if (chmod.exitCode != 0) {
        markTestSkipped('chmod is not available on this platform.');
        return;
      }
      var readable = true;
      try {
        file.readAsBytesSync();
      } on FileSystemException {
        // The file is unreadable now, which is the case under test.
        readable = false;
      }
      if (readable) {
        // A root user, or a filesystem that ignores the mode, leaves the file
        // readable; there is nothing to prove then.
        markTestSkipped('The file mode is not enforced on this platform.');
        return;
      }

      expect(tryParsePubspec(file), isNull);
    }, testOn: 'linux || mac-os');

    test('parses a valid pubspec', () {
      final file = pubspecFile('''
name: example
environment:
  sdk: ^3.11.0
dependencies:
  path: ^1.9.0
''');

      final pubspec = tryParsePubspec(file);

      expect(pubspec, isA<Pubspec>());
      expect(pubspec!.name, equals('example'));
      expect(pubspec.dependencies.keys, contains('path'));
    });

    test('tolerates valid-but-unmodeled keys', () {
      final file = pubspecFile('''
name: example
environment:
  sdk: ^3.11.0
flutter:
  uses-material-design: true
''');

      final pubspec = tryParsePubspec(file);

      expect(pubspec, isA<Pubspec>());
      expect(pubspec!.name, equals('example'));
    });
  });
}
