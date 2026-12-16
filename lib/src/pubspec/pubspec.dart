import 'dart:convert';
import 'dart:io';

import 'package:checked_yaml/checked_yaml.dart';
import 'package:pubspec_parse/pubspec_parse.dart';
import 'package:yaml/yaml.dart';

export 'package:pubspec_parse/pubspec_parse.dart';

/// {@template pubspec_dependency_type}
/// The classification of a package dependency.
/// {@endtemplate}
enum PubspecDependencyType._(final String value, final String optionName) {
  /// Another package that your package needs to work.
  ///
  /// See also:
  ///
  /// * [Dart's dependency documentation](https://dart.dev/tools/pub/dependencies)
  directMain._('direct main', 'direct-main'),

  /// Another package that your package needs during development.
  ///
  /// See also:
  ///
  /// * [Dart's developer dependency documentation](https://dart.dev/tools/pub/dependencies#dev-dependencies)
  directDev._('direct dev', 'direct-dev'),

  /// A dependency that your package indirectly uses because one of its
  /// dependencies requires it.
  ///
  /// See also:
  ///
  /// * [Dart's transitive dependency documentation](https://dart.dev/tools/pub/glossary#transitive-)
  transitive._('transitive', 'transitive'),

  ///  A dependency that your package overrides that is not already a
  /// `direct main` or `direct dev` dependency.
  ///
  /// See also:
  ///
  /// * [Dart's dependency override documentation](https://dart.dev/tools/pub/dependencies#dependency-overrides)
  directOverridden._('direct overridden', 'direct-overridden');

  factory parse(String value) {
    final type = tryParse(value);
    if (type != null) return type;

    throw ArgumentError.value(
      value,
      'value',
      'Invalid PubspecDependencyType value.',
    );
  }

  /// Parses a [PubspecDependencyType] from its `pubspec.lock` textual form.
  ///
  /// Returns `null` if [value] is not a valid dependency type.
  static PubspecDependencyType? tryParse(String value) => _valueMap[value];

  static final Map<String, PubspecDependencyType> _valueMap = {
    for (final type in PubspecDependencyType.values) type.value: type,
  };
}

/// Tolerantly parses a [Pubspec] from [pubspecFile].
///
/// Returns `null` when the file does not exist, when it cannot be read, or when
/// the input itself is malformed: bytes that are not UTF-8, invalid YAML, a
/// document that is not a map, or a shape the model does not accept. Parsing is
/// lenient so valid-but-unmodeled keys (e.g. a `flutter:` block) do not throw.
/// Any other failure is a bug of ours and is left to the caller.
Pubspec? tryParsePubspec(File pubspecFile) {
  if (!pubspecFile.existsSync()) return null;

  final contents = tryReadUtf8(pubspecFile);
  if (contents == null) return null;

  try {
    // Malformed input is checked here, so the model's own casts cannot throw a
    // TypeError: a document that is not a map, or one whose keys are not
    // strings, is not a pubspec.
    final yaml = loadYaml(contents);
    if (yaml is! Map) return null;
    if (yaml.keys.any((key) => key is! String)) return null;
    return Pubspec.parse(contents, lenient: true);
  } on YamlException {
    return null;
  } on ParsedYamlException {
    return null;
  }
}

/// Reads [file] as UTF-8, returning `null` when the file cannot be read or when
/// its bytes are not valid UTF-8.
///
/// A pubspec saved in another encoding is malformed input rather than a failure
/// of ours, and a file we are not allowed to read holds no pubspec to parse
/// either, so both are reported the way a missing file is: there is no pubspec
/// here.
String? tryReadUtf8(File file) {
  try {
    return utf8.decode(file.readAsBytesSync());
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
}
