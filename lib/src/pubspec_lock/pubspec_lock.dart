/// A simple parser for pubspec.lock files.
///
/// This is used by the `packages check license` command to check the type and
/// source of the dependencies to analyze. Hence, it is not a complete parser,
/// it only parses the information that is needed for the
/// `packages check license` command.
library;

import 'dart:collection';

import 'package:equatable/equatable.dart';
import 'package:very_good_cli/src/pubspec/pubspec.dart';
import 'package:yaml/yaml.dart';

/// {@template PubspecLockParseException}
/// Thrown when a [PubspecLock] fails to parse.
/// {@endtemplate}
class const PubspecLockParseException({
  /// A description of what could not be parsed, when it is known.
  final String? message,
}) implements Exception {
  /// {@macro PubspecLockParseException}
  this;

  @override
  String toString() {
    final message = this.message;
    return message == null
        ? 'PubspecLockParseException'
        : 'PubspecLockParseException: $message';
  }
}

/// {@template PubspecLock}
/// A representation of a pubspec.lock file.
/// {@endtemplate}
class const PubspecLock._({
  /// All the dependencies in the pubspec.lock file.
  required final UnmodifiableListView<PubspecLockPackage> packages,
}) {
  /// Parses a [PubspecLock] from a string.
  ///
  /// If no packages are found, an empty [PubspecLock] is returned.
  ///
  /// It throws a [PubspecLockParseException] if the string cannot be parsed
  /// as a [YamlMap], or if any of its package entries cannot be parsed. An
  /// entry is never skipped, so the packages that are read are always the ones
  /// the lock file declares.
  factory fromString(String content) {
    final Object? yaml;
    try {
      yaml = loadYaml(content);
    } on YamlException {
      throw const PubspecLockParseException();
    }

    if (yaml is! YamlMap) {
      throw const PubspecLockParseException();
    }

    if (!yaml.containsKey('packages')) {
      return PubspecLock.empty;
    }

    final packages = yaml['packages'];
    if (packages is! YamlMap) {
      throw const PubspecLockParseException(
        message: 'The "packages" entry of a pubspec.lock must be a map.',
      );
    }

    final parsedPackages = <PubspecLockPackage>[];
    for (final entry in packages.entries) {
      final name = entry.key;
      if (name is! String) {
        throw const PubspecLockParseException(
          message: 'A package entry of a pubspec.lock has no name.',
        );
      }

      final data = entry.value;
      if (data is! YamlMap) {
        throw PubspecLockParseException(
          message: 'The "$name" entry of a pubspec.lock is not a map.',
        );
      }

      parsedPackages.add(
        PubspecLockPackage.fromYamlMap(name: name, data: data),
      );
    }

    return PubspecLock._(packages: UnmodifiableListView(parsedPackages));
  }

  /// An empty [PubspecLock].
  static PubspecLock empty = PubspecLock._(packages: UnmodifiableListView([]));
}

/// {@template PubspecLockDependency}
/// A representation of a dependency in a pubspec.lock file.
/// {@endtemplate}
class const PubspecLockPackage({
  /// The name of the dependency.
  required final String name,

  /// {@macro pubspec_dependency_type}
  required final PubspecDependencyType type,

  /// Whether the dependency is hosted on pub.dev or not.
  required final bool isPubHosted,
}) extends Equatable {
  /// {@macro PubspecLockDependency}
  this;

  /// Parses a [PubspecLockPackage] from a [YamlMap].
  factory fromYamlMap({required String name, required YamlMap data}) {
    final dependency = data['dependency'];
    if (dependency is! String) {
      throw PubspecLockParseException(
        message: 'The "$name" entry of a pubspec.lock has no dependency type.',
      );
    }

    final dependencyType = PubspecDependencyType.tryParse(dependency);
    if (dependencyType == null) {
      throw PubspecLockParseException(
        message:
            'The "$name" entry of a pubspec.lock has an unknown dependency '
            'type "$dependency".',
      );
    }

    final source = data['source'];
    if (source is! String) {
      throw PubspecLockParseException(
        message: 'The "$name" entry of a pubspec.lock has no source.',
      );
    }

    var isPubHosted = false;
    if (source == 'hosted') {
      final description = data['description'];
      if (description is! YamlMap) {
        throw PubspecLockParseException(
          message: 'The "$name" entry of a pubspec.lock has no description.',
        );
      }

      final url = description['url'];
      if (url is! String) {
        throw PubspecLockParseException(
          message: 'The "$name" entry of a pubspec.lock has no hosted url.',
        );
      }

      isPubHosted = url == 'https://pub.dev';
    }

    return PubspecLockPackage(
      name: name,
      type: dependencyType,
      isPubHosted: isPubHosted,
    );
  }

  @override
  List<Object?> get props => [type, isPubHosted];
}
