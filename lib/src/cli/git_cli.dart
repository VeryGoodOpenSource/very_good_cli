part of 'cli.dart';

/// {@template unreachable_git_dependency}
/// Thrown when `flutter pub get` encounters an unreachable git dependency.
/// {@endtemplate}
class const UnreachableGitDependency({
  /// The associated git remote [Uri].
  required final Uri remote,
}) implements Exception {
  /// {@macro unreachable_git_dependency}
  this;

  @override
  String toString() {
    return '''
$remote is unreachable.
Make sure the remote exists and you have the correct access rights.''';
  }
}

/// Git CLI
class Git {
  /// Determine whether the [remote] is reachable.
  static Future<void> reachable(Uri remote, {required Logger logger}) async {
    try {
      await _Cmd.run('git', [
        'ls-remote',
        '--get-url',
        '$remote',
        '--exit-code',
      ], logger: logger);
    } on Exception catch (_) {
      throw UnreachableGitDependency(remote: remote);
    }
  }

  /// Returns the paths of files changed between [base] and [head].
  ///
  /// The three-dot form diffs against the merge base so changes on [base]
  /// since the branch point are excluded.
  ///
  /// Uses `-z` so paths with non-ASCII or special characters are not quoted.
  static Future<List<String>> changedFiles({
    required String base,
    required String head,
    required String cwd,
    required Logger logger,
  }) async {
    final result = await _Cmd.run(
      'git',
      ['diff', '--name-only', '-z', '$base...$head'],
      runInShell: false,
      workingDirectory: cwd,
      logger: logger,
    );
    return (result.stdout as String)
        .split('\x00')
        .where((line) => line.isNotEmpty)
        .toList();
  }

  /// Resolves [ref] to a commit SHA, or returns `null` if it names no commit.
  static Future<String?> resolveCommit(
    String ref, {
    required String cwd,
    required Logger logger,
  }) async {
    final result = await _Cmd.run(
      'git',
      ['rev-parse', '--verify', '--quiet', '$ref^{commit}'],
      throwOnError: false,
      runInShell: false,
      workingDirectory: cwd,
      logger: logger,
    );
    if (result.exitCode != 0) return null;
    return (result.stdout as String).trim();
  }
}
