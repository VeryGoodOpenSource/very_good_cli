import 'dart:convert';
import 'dart:io';

import 'package:glob/glob.dart';
import 'package:glob/list_local_fs.dart';
import 'package:json_annotation/json_annotation.dart';
import 'package:mason_logger/mason_logger.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as path;
import 'package:very_good_cli/src/pubspec/pubspec.dart';
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

part 'workspace_dependency_collector.dart';

const _pubspecBasename = 'pubspec.yaml';

const _pubspecOverridesBasename = 'pubspec_overrides.yaml';

const _overridableKeys = <String>{
  'workspace',
  'resolution',
  'dependency_overrides',
};

final _globCharacters = RegExp(r'[*?\[\]{}]');

/// Lists the entities that match [glob] under the directory at [root].
typedef ListGlob = List<FileSystemEntity> Function(Glob glob, String root);

List<FileSystemEntity> _listGlob(Glob glob, String root) =>
    glob.listSync(root: root);

/// {@template PubspecWorkspaceParseException}
/// Thrown when the `pubspec.yaml` of a [PubspecWorkspace] root exists but
/// cannot be parsed.
/// {@endtemplate}
class const PubspecWorkspaceParseException({
  /// The `pubspec.yaml` that could not be parsed.
  required final File pubspecFile,
}) implements Exception {
  /// {@macro PubspecWorkspaceParseException}
  this;

  @override
  String toString() =>
      'PubspecWorkspaceParseException: Could not parse ${pubspecFile.path}.';
}

/// {@template PubspecWorkspaceNotFoundException}
/// Thrown when a directory is not the root of a [PubspecWorkspace] (it has no
/// `pubspec.yaml`, or its `pubspec.yaml` does not declare a `workspace:`
/// list), or when no [PubspecWorkspace] encloses it.
/// {@endtemplate}
class const PubspecWorkspaceNotFoundException({
  /// The directory in which a workspace root was looked for.
  required final Directory directory,

  /// The closest `pubspec.yaml` that was found but does not declare a
  /// `workspace:` list, if any.
  final File? pubspecFile,
}) implements Exception {
  /// {@macro PubspecWorkspaceNotFoundException}
  this;

  @override
  String toString() =>
      '''PubspecWorkspaceNotFoundException: No Pub workspace root found for ${directory.path}.''';
}

/// {@template PubspecWorkspace}
/// A representation of a Pub workspace: the [root] package whose pubspec
/// declares a `workspace:` list, and the member [entries] it lists.
///
/// The root's `pubspec_overrides.yaml`, if present, is overlaid on its
/// `pubspec.yaml`, matching Pub's override semantics for `workspace`,
/// `resolution`, and `dependency_overrides`.
/// {@endtemplate}
class const PubspecWorkspace._({
  /// The directory of the workspace root package.
  required final Directory root,

  /// The pubspec of the workspace root package, overrides included.
  required final Pubspec pubspec,

  /// The entries of the `workspace:` list, as written in the root pubspec.
  ///
  /// Each entry is either a literal member path or a glob, relative to
  /// [root].
  required final List<String> entries,
}) {
  /// Reads the [PubspecWorkspace] rooted at [directory].
  ///
  /// It throws a [PubspecWorkspaceNotFoundException] if [directory] has no
  /// `pubspec.yaml`, or if that pubspec does not declare a `workspace:` list
  /// (an empty list is still a workspace).
  ///
  /// It throws a [PubspecWorkspaceParseException] if the `pubspec.yaml` exists
  /// but cannot be parsed.
  factory fromDirectory(Directory directory) {
    final read = _readPubspec(directory);
    if (read == null) {
      throw PubspecWorkspaceNotFoundException(directory: directory);
    }

    final entries = read.pubspec.workspace;
    if (entries == null) {
      throw PubspecWorkspaceNotFoundException(
        directory: directory,
        pubspecFile: read.file,
      );
    }

    return PubspecWorkspace._(
      root: directory,
      pubspec: read.pubspec,
      entries: List.unmodifiable(entries),
    );
  }

  /// Finds the closest [PubspecWorkspace] that encloses [directory]: the
  /// nearest ancestor of [directory] whose pubspec declares a `workspace:`
  /// list.
  ///
  /// The [directory] itself is never the root of the workspace that encloses
  /// it, and it does not need to exist yet.
  ///
  /// The search climbs past ancestor packages that are themselves workspace
  /// members (`resolution: workspace`) and stops at the first ancestor
  /// package that is neither a member nor a root: Pub rejects a member that
  /// is nested in a package outside of its workspace.
  ///
  /// It throws a [PubspecWorkspaceNotFoundException] if no workspace root is
  /// found. Its `pubspecFile` is the closest ancestor `pubspec.yaml` that
  /// does not declare a `workspace:` list, if any.
  ///
  /// It throws a [PubspecWorkspaceParseException] if a `pubspec.yaml` found on
  /// the way up cannot be parsed.
  ///
  /// When [ceiling] is given, the search checks it but does not climb above
  /// it, so tests do not depend on the directories above the system temporary
  /// directory.
  factory enclosing(
    Directory directory, {
    @visibleForTesting Directory? ceiling,
  }) {
    File? closestPubspecFile;
    var current = Directory(path.normalize(path.absolute(directory.path)));
    final ceilingPath = ceiling == null
        ? null
        : path.normalize(path.absolute(ceiling.path));

    while (current.path != ceilingPath && current.parent.path != current.path) {
      current = current.parent;
      final read = _readPubspec(current);
      if (read == null) continue;

      final entries = read.pubspec.workspace;
      if (entries != null) {
        return PubspecWorkspace._(
          root: current,
          pubspec: read.pubspec,
          entries: List.unmodifiable(entries),
        );
      }

      closestPubspecFile ??= read.file;
      if (read.pubspec.resolution != 'workspace') break;
    }

    throw PubspecWorkspaceNotFoundException(
      directory: directory,
      pubspecFile: closestPubspecFile,
    );
  }

  /// The `workspace:` entry that lists the package at [member] in the pubspec
  /// of the package at [root]: the path of [member] relative to [root], with
  /// `/` separators.
  static String entryBetween(Directory root, Directory member) {
    final relative = path.relative(
      path.absolute(member.path),
      from: path.absolute(root.path),
    );
    return path.posix.joinAll(path.split(relative));
  }

  /// The `workspace:` entry that lists the package at [member]: its path
  /// relative to [root], with `/` separators.
  String entryFor(Directory member) => entryBetween(root, member);

  /// Whether the package at [member] is already covered by one of the
  /// [entries], either as a literal path or through a glob.
  bool includes(Directory member) {
    final memberEntry = entryFor(member);
    return entries.any(
      (entry) => Glob(
        path.posix.normalize(entry),
        context: path.posix,
      ).matches(memberEntry),
    );
  }

  /// Adds the packages at [members] to the `workspace:` list of the root
  /// pubspec, skipping those the workspace already [includes].
  ///
  /// The list is edited in the file that declares it: the root's
  /// `pubspec_overrides.yaml` when it sets `workspace:`, its `pubspec.yaml`
  /// otherwise. Comments and formatting of that file are preserved.
  ///
  /// Returns the workspace as it is after the edit: the new entries follow
  /// the existing [entries], in alphabetical order. This instance is a
  /// snapshot and is not updated.
  PubspecWorkspace addMembers(Iterable<Directory> members) {
    final added = {
      for (final member in members)
        if (!includes(member)) entryFor(member),
    }.toList()..sort();
    if (added.isEmpty) return this;

    final file = _workspaceFile;
    final editor = YamlEditor(file.readAsStringSync());
    if (entries.isEmpty) {
      editor.update([
        'workspace',
      ], wrapAsYamlNode(added, collectionStyle: CollectionStyle.BLOCK));
    } else {
      for (final entry in added) {
        editor.appendToList(['workspace'], entry);
      }
    }
    file.writeAsStringSync(editor.toString());

    return PubspecWorkspace.fromDirectory(root);
  }

  File get _workspaceFile {
    final overridesFile = File(path.join(root.path, _pubspecOverridesBasename));
    if (overridesFile.existsSync()) {
      try {
        final overrides = loadYaml(overridesFile.readAsStringSync());
        if (overrides is Map && overrides.containsKey('workspace')) {
          return overridesFile;
        }
      } on YamlException catch (_) {}
    }
    return File(path.join(root.path, _pubspecBasename));
  }

  /// Resolves the directly-declared dependencies across this workspace,
  /// mapping each dependency name to its workspace-wide
  /// [PubspecDependencyType].
  ///
  /// Walks the root and every member `pubspec.yaml` (recursively following
  /// nested `workspace:` lists and glob entries) and unions their declared
  /// dependencies. Each package's `pubspec_overrides.yaml`, if present, is
  /// overlaid on its `pubspec.yaml` before the walk.
  ///
  /// Precedence when a name appears under multiple types across members:
  /// `directMain` > `directDev` > `directOverridden` (approximates pub's
  /// precedence). Names not directly declared by any member are absent from
  /// the map; the caller treats an absent name as
  /// [PubspecDependencyType.transitive].
  ///
  /// [logger] receives a warning for every skipped member.
  ///
  /// The workspace is walked by [collector], which defaults to a fresh
  /// [WorkspaceDependencyCollector] reporting to [logger].
  Map<String, PubspecDependencyType> resolveDependencies({
    required Logger logger,
    @visibleForTesting WorkspaceDependencyCollector? collector,
  }) {
    final workspaceCollector =
        (collector ?? WorkspaceDependencyCollector(logger: logger))
          ..visit(root, pubspec);
    return workspaceCollector.classify();
  }

  /// Whether the package rooted at [directory] declares
  /// `resolution: workspace`, indicating it is a member of a Pub workspace.
  ///
  /// Honors a sibling `pubspec_overrides.yaml`, since Pub allows the
  /// `resolution` key to be set there instead of in `pubspec.yaml`.
  static bool declaresWorkspaceResolution(Directory directory) {
    final pubspec = _tryParsePubspecWithOverrides(directory);
    return pubspec?.resolution == 'workspace';
  }
}

/// Parses the [output] of `dart pub workspace list --json` into the paths of
/// the packages of the workspace, the workspace root included.
///
/// Throws a [FormatException] when [output] is not the JSON Pub prints.
List<String> parseWorkspacePackagePaths(String output) {
  final workspace = jsonDecode(output) as Map<String, dynamic>;
  return [
    for (final package in workspace['packages'] as List<dynamic>)
      (package as Map<String, dynamic>)['path'] as String,
  ];
}

({File file, Pubspec pubspec})? _readPubspec(Directory directory) {
  final file = File(path.join(directory.path, _pubspecBasename));
  if (!file.existsSync()) return null;

  final pubspec = _tryParsePubspecWithOverrides(directory);
  if (pubspec == null) throw PubspecWorkspaceParseException(pubspecFile: file);

  return (file: file, pubspec: pubspec);
}

Pubspec? _tryParsePubspecWithOverrides(Directory directory) {
  final pubspecFile = File(path.join(directory.path, _pubspecBasename));
  if (!pubspecFile.existsSync()) return null;

  final overridesFile = File(
    path.join(directory.path, _pubspecOverridesBasename),
  );

  if (!overridesFile.existsSync()) return tryParsePubspec(pubspecFile);

  final pubspecContents = tryReadUtf8(pubspecFile);
  if (pubspecContents == null) return tryParsePubspec(pubspecFile);

  final overridesContents = tryReadUtf8(overridesFile);
  if (overridesContents == null) return tryParsePubspec(pubspecFile);

  try {
    final pubspecYaml = loadYaml(pubspecContents);
    if (pubspecYaml is! Map) return tryParsePubspec(pubspecFile);
    if (pubspecYaml.keys.any((key) => key is! String)) {
      return tryParsePubspec(pubspecFile);
    }

    final overridesYaml = loadYaml(overridesContents);

    final merged = <String, dynamic>{
      for (final entry in pubspecYaml.entries) entry.key as String: entry.value,
    };

    if (overridesYaml is Map) {
      for (final key in _overridableKeys) {
        if (overridesYaml.containsKey(key)) {
          merged[key] = overridesYaml[key];
        }
      }
    }

    return Pubspec.fromJson(merged, lenient: true);
    // Malformed input falls back to the pubspec.yaml alone instead of treating
    // the whole package as broken. Anything else is a bug of ours and surfaces.
  } on YamlException {
    return tryParsePubspec(pubspecFile);
  } on CheckedFromJsonException {
    // Pubspec.parse wraps this one, but fromJson, which this path calls to
    // apply the overrides, throws it directly.
    return tryParsePubspec(pubspecFile);
  }
}

Iterable<Directory> _expandMembers(
  Directory base,
  String entry, {
  required bool isLiteral,
  required Logger logger,
  required ListGlob listGlob,
}) {
  List<FileSystemEntity> matches;
  try {
    matches = listGlob(Glob(entry), base.path);
  } on FileSystemException {
    matches = const [];
  }

  var directories = matches.whereType<Directory>().toList();
  if (!isLiteral) {
    directories = directories
        .where(
          (directory) =>
              File(path.join(directory.path, _pubspecBasename)).existsSync(),
        )
        .toList();
  }

  if (directories.isEmpty) {
    if (isLiteral) {
      logger.warn(
        '''No workspace member directory matched "$entry" (resolved from ${base.path}).''',
      );
    }
    return const [];
  }

  return directories;
}
