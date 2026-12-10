import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:very_good_cli/src/cli/cli.dart';

void main() {
  group(TestCacheStore, () {
    const flutterCache = 'a.cache.dill.track.dill';

    late Directory root;
    late TestCacheStore store;
    late String package;

    File storeFile(String name, {TestRunType type = TestRunType.flutter}) =>
        File(p.join(store.path, type.name, name));

    File packageFile(String name, {TestRunType type = TestRunType.flutter}) =>
        File(p.join(type.testCacheOf(package), name));

    void write(File file, String content, {DateTime? modified}) {
      file
        ..createSync(recursive: true)
        ..writeAsStringSync(content);
      if (modified != null) file.setLastModifiedSync(modified);
    }

    setUp(() {
      root = Directory.systemTemp.createTempSync();
      addTearDown(() => root.deleteSync(recursive: true));
      store = TestCacheStore.ofWorkspace(root.path);
      package = p.join(root.path, 'package');
      Directory(p.join(package, 'test')).createSync(recursive: true);
    });

    test('lives in the .dart_tool directory of the workspace', () {
      expect(
        TestCacheStore.ofWorkspace('.').path,
        equals(p.join(p.current, '.dart_tool', 'very_good_cli', 'test_cache')),
      );
    });

    test('returns the result of the tests', () async {
      expect(
        await store.run(package, TestRunType.flutter, () async => 42),
        equals(42),
      );
    });

    test('keeps the compiled tests a package writes', () async {
      await store.run(package, TestRunType.flutter, () async {
        write(packageFile(flutterCache), 'compiled');
        write(packageFile('other.dill'), 'other');
        return 0;
      });

      expect(storeFile(flutterCache).readAsStringSync(), equals('compiled'));
      expect(storeFile('other.dill').existsSync(), isFalse);
    });

    test('starts a package from the compiled tests used last', () async {
      final yesterday = DateTime.now().subtract(const Duration(days: 1));
      write(storeFile('old.cache.dill.track.dill'), 'old', modified: yesterday);
      write(storeFile(flutterCache), 'latest');

      await store.run(package, TestRunType.flutter, () async {
        expect(packageFile(flutterCache).readAsStringSync(), equals('latest'));
        expect(packageFile('old.cache.dill.track.dill').existsSync(), isFalse);
        write(packageFile(flutterCache), 'recompiled');
        return 0;
      });

      expect(packageFile(flutterCache).readAsStringSync(), 'recompiled');
    });

    test('keeps compiled tests without widget creation tracking', () async {
      await store.run(package, TestRunType.flutter, () async {
        write(packageFile('a.cache.dill'), 'compiled');
        return 0;
      });

      expect(storeFile('a.cache.dill').readAsStringSync(), equals('compiled'));
    });

    test('leaves the compiled tests a package has alone', () async {
      write(storeFile(flutterCache), 'shared');
      write(packageFile(flutterCache), 'own');

      await store.run(package, TestRunType.flutter, () async {
        expect(packageFile(flutterCache).readAsStringSync(), equals('own'));
        return 0;
      });

      expect(storeFile(flutterCache).readAsStringSync(), equals('shared'));
    });

    test(
      'leaves a package with compiled tests for other options alone',
      () async {
        write(storeFile(flutterCache), 'shared');
        write(packageFile('b.cache.dill.track.dill'), 'own');

        await store.run(package, TestRunType.flutter, () async {
          expect(packageFile(flutterCache).existsSync(), isFalse);
          return 0;
        });
      },
    );

    test('deletes the copy a package did not use', () async {
      write(storeFile(flutterCache), 'shared');

      await store.run(package, TestRunType.flutter, () async {
        write(packageFile('b.cache.dill.track.dill'), 'other options');
        return 0;
      });

      expect(packageFile(flutterCache).existsSync(), isFalse);
      expect(
        storeFile('b.cache.dill.track.dill').readAsStringSync(),
        equals('other options'),
      );
    });

    test('marks the options a package used as used last', () async {
      final yesterday = DateTime.now().subtract(const Duration(days: 1));
      write(storeFile(flutterCache), 'shared', modified: yesterday);
      write(packageFile(flutterCache), 'own');

      await store.run(package, TestRunType.flutter, () async => 0);

      expect(storeFile(flutterCache).readAsStringSync(), equals('shared'));
      expect(
        storeFile(flutterCache).lastModifiedSync().isAfter(yesterday),
        isTrue,
      );
    });

    test('replaces the store file with the one a seeded package wrote, '
        'once per run', () async {
      write(storeFile(flutterCache), 'old');

      await store.run(package, TestRunType.flutter, () async {
        write(packageFile(flutterCache), 'fresh');
        return 0;
      });
      expect(storeFile(flutterCache).readAsStringSync(), equals('fresh'));

      package = p.join(root.path, 'other');
      Directory(p.join(package, 'test')).createSync(recursive: true);
      await store.run(package, TestRunType.flutter, () async {
        write(packageFile(flutterCache), 'fresher');
        return 0;
      });
      expect(storeFile(flutterCache).readAsStringSync(), equals('fresh'));
    });

    test('leaves a package without a test directory alone', () async {
      write(storeFile(flutterCache), 'shared');
      Directory(p.join(package, 'test')).deleteSync();

      expect(
        await store.run(package, TestRunType.flutter, () async {
          expect(packageFile(flutterCache).existsSync(), isFalse);
          return 1;
        }),
        equals(1),
      );
    });

    test('runs the tests when the store cannot be written', () async {
      File(store.path).createSync(recursive: true);

      expect(
        await store.run(package, TestRunType.flutter, () async {
          write(packageFile(flutterCache), 'compiled');
          return 0;
        }),
        equals(0),
      );
    });

    test('removes the temporary file of a failed copy', () async {
      final blocked = Directory(storeFile(flutterCache).path)
        ..createSync(recursive: true);
      File(p.join(blocked.path, 'file')).createSync();

      await store.run(package, TestRunType.flutter, () async {
        write(packageFile(flutterCache), 'compiled');
        return 0;
      });

      expect(
        Directory(p.dirname(blocked.path))
            .listSync()
            .map((e) => p.basename(e.path)),
        equals([flutterCache]),
      );
    });

    test('keeps the compiled tests when the tests throw', () async {
      await expectLater(
        store.run(package, TestRunType.flutter, () async {
          write(packageFile(flutterCache), 'compiled');
          throw Exception('oops');
        }),
        throwsException,
      );

      expect(storeFile(flutterCache).existsSync(), isTrue);
    });

    test('keeps the compiled tests of dart test apart', () async {
      const dartCache = 'incremental_kernel.abc';
      write(storeFile(flutterCache), 'flutter');

      await store.run(package, TestRunType.dart, () async {
        expect(packageFile(flutterCache).existsSync(), isFalse);
        write(packageFile(dartCache, type: TestRunType.dart), 'dart');
        return 0;
      });

      expect(
        storeFile(dartCache, type: TestRunType.dart).readAsStringSync(),
        equals('dart'),
      );
    });
    group('on macOS', () {
      setUp(() => store.isMacOSOverride = true);

      test('clones the compiled tests with cp -c', () async {
        write(storeFile(flutterCache), 'stored');
        final calls = <List<String>>[];

        await ProcessOverrides.runZoned(
          () => store.run(package, TestRunType.flutter, () async {
            expect(
              packageFile(flutterCache).readAsStringSync(),
              equals('stored'),
            );
            return 0;
          }),
          runProcess:
              (
                executable,
                arguments, {
                runInShell = false,
                workingDirectory,
              }) async {
                calls.add([executable, ...arguments]);
                File(arguments[1]).copySync(arguments[2]);
                return ProcessResult(0, 0, '', '');
              },
        );

        expect(calls, hasLength(1));
        expect(
          calls.single.take(3),
          equals(['cp', '-c', storeFile(flutterCache).path]),
        );
      });

      test('runs the tests without the store when cp -c fails', () async {
        write(storeFile(flutterCache), 'stored');

        final result = await ProcessOverrides.runZoned(
          () => store.run(package, TestRunType.flutter, () async {
            expect(packageFile(flutterCache).existsSync(), isFalse);
            return 0;
          }),
          runProcess: (
            executable,
            arguments, {
            runInShell = false,
            workingDirectory,
          }) async => ProcessResult(0, 1, '', 'error'),
        );

        expect(result, equals(0));
      });

      test('runs the tests without the store when cp cannot start', () async {
        write(storeFile(flutterCache), 'stored');

        final result = await ProcessOverrides.runZoned(
          () => store.run(package, TestRunType.flutter, () async => 0),
          runProcess: (
            executable,
            arguments, {
            runInShell = false,
            workingDirectory,
          }) async => throw const ProcessException('cp', []),
        );

        expect(result, equals(0));
      });
    });

    test('copies the compiled tests on other systems', () async {
      store.isMacOSOverride = false;
      write(storeFile(flutterCache), 'stored');

      await ProcessOverrides.runZoned(
        () => store.run(package, TestRunType.flutter, () async {
          expect(
            packageFile(flutterCache).readAsStringSync(),
            equals('stored'),
          );
          return 0;
        }),
        runProcess: (
          executable,
          arguments, {
          runInShell = false,
          workingDirectory,
        }) => fail('should not run a process'),
      );
    });
  });
}
