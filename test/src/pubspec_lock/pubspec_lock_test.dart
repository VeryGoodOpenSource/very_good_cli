// Ensures we don't have to use const constructors
// and instances are created at runtime.
// ignore_for_file: prefer_const_constructors

import 'package:test/test.dart';
import 'package:very_good_cli/src/pubspec/pubspec.dart';
import 'package:very_good_cli/src/pubspec_lock/pubspec_lock.dart';

void main() {
  group('$PubspecLock', () {
    group('fromString', () {
      test('parses correctly', () {
        final pubspecLock = PubspecLock.fromString(_pubspecLockContent);

        expect(
          pubspecLock.packages,
          equals([
            PubspecLockPackage(
              name: 'very_good_test_runner',
              type: PubspecDependencyType.directMain,
              isPubHosted: true,
            ),
            PubspecLockPackage(
              name: 'very_good_analysis',
              type: PubspecDependencyType.directDev,
              isPubHosted: true,
            ),
            PubspecLockPackage(
              name: 'yaml',
              type: PubspecDependencyType.transitive,
              isPubHosted: true,
            ),
            PubspecLockPackage(
              name: 'path',
              type: PubspecDependencyType.directOverridden,
              isPubHosted: true,
            ),
            PubspecLockPackage(
              name: 'foo',
              type: PubspecDependencyType.directMain,
              isPubHosted: false,
            ),
            PubspecLockPackage(
              name: 'yaml2',
              type: PubspecDependencyType.transitive,
              isPubHosted: false,
            ),
          ]),
        );
      });

      test('throws a $PubspecLockParseException when content is empty', () {
        expect(
          () => PubspecLock.fromString(''),
          throwsA(isA<PubspecLockParseException>()),
        );
      });

      test(
        'throws a $PubspecLockParseException naming the entry that cannot be '
        'parsed',
        () {
          expect(
            () => PubspecLock.fromString(_unparseablePackagePubspecLockContent),
            throwsA(
              isA<PubspecLockParseException>().having(
                (exception) => exception.message,
                'message',
                contains('broken'),
              ),
            ),
          );
        },
      );

      test('throws a $PubspecLockParseException on invalid YAML', () {
        expect(
          () => PubspecLock.fromString('packages: [unclosed'),
          throwsA(isA<PubspecLockParseException>()),
        );
      });

      test(
        'throws a $PubspecLockParseException when packages is not a map',
        () {
          expect(
            () => PubspecLock.fromString('packages: [1, 2]'),
            throwsA(isA<PubspecLockParseException>()),
          );
        },
      );

      test('throws a $PubspecLockParseException when an entry has no name', () {
        expect(
          () => PubspecLock.fromString(_namelessPackagePubspecLockContent),
          throwsA(isA<PubspecLockParseException>()),
        );
      });

      test(
        'throws a $PubspecLockParseException when an entry is not a map',
        () {
          expect(
            () => PubspecLock.fromString(_nonMapPackagePubspecLockContent),
            throwsA(isA<PubspecLockParseException>()),
          );
        },
      );

      test(
        'throws a $PubspecLockParseException on an unknown dependency type',
        () {
          expect(
            () => PubspecLock.fromString(_unknownDependencyPubspecLockContent),
            throwsA(
              isA<PubspecLockParseException>().having(
                (exception) => exception.message,
                'message',
                contains('unknown dependency type'),
              ),
            ),
          );
        },
      );

      test(
        'throws a $PubspecLockParseException when an entry has no source',
        () {
          expect(
            () => PubspecLock.fromString(_sourcelessPackagePubspecLockContent),
            throwsA(isA<PubspecLockParseException>()),
          );
        },
      );

      test('throws a $PubspecLockParseException when a hosted entry has no '
          'description', () {
        expect(
          () => PubspecLock.fromString(
            _hostedPackageWithoutDescriptionPubspecLockContent,
          ),
          throwsA(isA<PubspecLockParseException>()),
        );
      });

      test(
        'throws a $PubspecLockParseException when a hosted entry has no url',
        () {
          expect(
            () => PubspecLock.fromString(
              _hostedPackageWithoutUrlPubspecLockContent,
            ),
            throwsA(isA<PubspecLockParseException>()),
          );
        },
      );

      test('returns empty PubspecLock when content has no packages entry', () {
        final pubspecLock = PubspecLock.fromString(_emptyPubspecLockContent);
        expect(pubspecLock.packages, isEmpty);
      });
    });
  });

  group('$PubspecLockParseException', () {
    test('toString includes the message when there is one', () {
      expect(
        const PubspecLockParseException(message: 'broken entry').toString(),
        'PubspecLockParseException: broken entry',
      );
    });

    test('toString omits the message when there is none', () {
      expect(
        const PubspecLockParseException().toString(),
        'PubspecLockParseException',
      );
    });
  });

  group('$PubspecLockPackage', () {
    test('can be instantiated', () {
      expect(
        PubspecLockPackage(
          name: 'foo',
          type: PubspecDependencyType.directMain,
          isPubHosted: true,
        ),
        isA<PubspecLockPackage>(),
      );
    });

    test('supports value equality', () {
      final package1 = PubspecLockPackage(
        name: 'foo',
        type: PubspecDependencyType.directMain,
        isPubHosted: true,
      );
      final package2 = PubspecLockPackage(
        name: 'foo',
        type: PubspecDependencyType.directMain,
        isPubHosted: true,
      );
      final package3 = PubspecLockPackage(
        name: 'bar',
        type: PubspecDependencyType.transitive,
        isPubHosted: false,
      );

      expect(package1, equals(package2));
      expect(package1, isNot(equals(package3)));
      expect(package2, isNot(equals(package3)));
    });
  });
}

/// An example pubspec.lock content used to test the [PubspecLock] class.
///
/// It has been artificially crafted to include:
/// - one pub hosted direct package entry
/// - one pub hosted direct dev package entry
/// - one pub hosted transitive package entry
/// - one pub hosted overridden package entry
/// - one invalid package entry
/// - one not pub hosted transitive package entry
const _pubspecLockContent = '''
packages:
  very_good_test_runner:
    dependency: "direct main"
    description:
      name: very_good_test_runner
      sha256: "4d41e5d7677d259b9a1599c78645ac2d36bc2bd6ff7773507bcb0bab41417fe2"
      url: "https://pub.dev"
    source: hosted
    version: "0.1.2"
  very_good_analysis:
    dependency: "direct dev"
    description:
      name: very_good_analysis
      sha256: "9ae7f3a3bd5764fb021b335ca28a34f040cd0ab6eec00a1b213b445dae58a4b8"
      url: "https://pub.dev"
    source: hosted
    version: "5.1.0"
  yaml:
    dependency: transitive
    description:
      name: yaml
      sha256: "75769501ea3489fca56601ff33454fe45507ea3bfb014161abc3b43ae25989d5"
      url: "https://pub.dev"
    source: hosted
    version: "3.1.2"
  path:
    dependency: "direct overridden"
    description:
      name: path
      sha256: "087ce49c3f0dc39180befefc60fdb4acd8f8620e5682fe2476afd0b3688bb4af"
      url: "https://pub.dev"
    source: hosted
    version: "1.9.0"
  foo:
    dependency: "direct main"
    description:
      path: "packages/foo"
      relative: true
    source: path
    version: "1.0.0+1"
  yaml2:
    dependency: transitive
    description:
      name: yaml
      sha256: "75769501ea3489fca56601ff33454fe45507ea3bfb014161abc3b43ae25989d5"
      url: "https://not-pub.dev"
    source: hosted
    version: "3.1.2"
sdks:
  dart: ">=3.10.0 <4.0.0"

''';

/// A pubspec.lock whose `broken` entry has no dependency type.
const _unparseablePackagePubspecLockContent = '''
packages:
  yaml:
    dependency: transitive
    description:
      name: yaml
      sha256: "75769501ea3489fca56601ff33454fe45507ea3bfb014161abc3b43ae25989d5"
      url: "https://pub.dev"
    source: hosted
    version: "3.1.2"
  broken:
    description:
      name: broken
      url: "https://pub.dev"
    source: hosted
    version: "1.0.0"
sdks:
  dart: ">=3.10.0 <4.0.0"

''';

/// A pubspec.lock whose only package entry has no name.
const _namelessPackagePubspecLockContent = '''
packages:
  1:
    dependency: transitive
    description:
      name: yaml
      url: "https://pub.dev"
    source: hosted
    version: "3.1.2"

''';

/// A pubspec.lock whose only package entry is not a map.
const _nonMapPackagePubspecLockContent = '''
packages:
  yaml: transitive

''';

/// A pubspec.lock whose only package entry has an unknown dependency type.
const _unknownDependencyPubspecLockContent = '''
packages:
  yaml:
    dependency: "direct mystery"
    description:
      name: yaml
      url: "https://pub.dev"
    source: hosted
    version: "3.1.2"

''';

/// A pubspec.lock whose only package entry has no source.
const _sourcelessPackagePubspecLockContent = '''
packages:
  yaml:
    dependency: transitive
    description:
      name: yaml
      url: "https://pub.dev"
    version: "3.1.2"

''';

/// A pubspec.lock whose only hosted package entry has no description.
const _hostedPackageWithoutDescriptionPubspecLockContent = '''
packages:
  yaml:
    dependency: transitive
    source: hosted
    version: "3.1.2"

''';

/// A pubspec.lock whose only hosted package entry has no url.
const _hostedPackageWithoutUrlPubspecLockContent = '''
packages:
  yaml:
    dependency: transitive
    description:
      name: yaml
    source: hosted
    version: "3.1.2"

''';

/// A valid pubspec lock file with no packages.
const _emptyPubspecLockContent = '''
sdks:
  dart: ">=3.10.0 <4.0.0"

''';
