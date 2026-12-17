part of 'cli.dart';

/// {@template test_cache_store}
/// The compiled tests shared by the packages of a Pub workspace.
///
/// The packages of a workspace resolve their dependencies to the same files,
/// so the compiled tests of one package are a valid starting point for another:
/// the compiler only recompiles what differs, instead of every dependency.
/// {@endtemplate}
class TestCacheStore(
  /// The directory the compiled tests are kept in.
  final String path,
) {
  /// {@macro test_cache_store}
  this;

  /// The store of the workspace rooted at [workspaceRoot].
  new ofWorkspace(String workspaceRoot)
    : this(
        p.normalize(
          p.absolute(
            workspaceRoot,
            '.dart_tool',
            'very_good_cli',
            'test_cache',
          ),
        ),
      );

  /// The store files replaced in this run.
  final _refreshed = <String>{};

  /// Whether this runs on macOS, which can be overridden for testing purposes.
  @visibleForTesting
  bool? isMacOSOverride;
  bool get _isMacOS => isMacOSOverride ?? Platform.isMacOS;

  /// Runs [test] on the package at [packageRoot], starting from the compiled
  /// tests in the store and keeping the ones it writes.
  ///
  /// The store only saves time: failing to read or write it doesn't fail the
  /// tests.
  Future<int> run(
    String packageRoot,
    TestRunType testType,
    Future<int> Function() test,
  ) async {
    if (!Directory(p.join(packageRoot, 'test')).existsSync()) {
      return await test();
    }

    final seeded = await _attempt(() => _seed(packageRoot, testType));
    try {
      return await test();
    } finally {
      await _attempt(() => _keep(packageRoot, testType, seeded: seeded));
    }
  }

  /// Copies the compiled tests used last into the package at [packageRoot],
  /// unless it has compiled tests of its own.
  ///
  /// The store keeps one file per set of test options, and packages can use
  /// different ones. Only the one used last is copied, as the likeliest match.
  Future<({File file, FileStat stat})?> _seed(
    String packageRoot,
    TestRunType testType,
  ) async {
    final cache = Directory(testType.testCacheOf(packageRoot));
    if (_latest(testType, cache) != null) return null;
    final latest = _latest(testType, Directory(p.join(path, testType.name)));
    if (latest == null) return null;
    final target = File(p.join(cache.path, p.basename(latest.path)));
    await _copy(latest, target.path);
    return (file: target, stat: target.statSync());
  }

  /// Keeps the compiled tests the package at [packageRoot] wrote last, and
  /// deletes the [seeded] copy if the package didn't use it.
  Future<void> _keep(
    String packageRoot,
    TestRunType testType, {
    required ({File file, FileStat stat})? seeded,
  }) async {
    if (seeded case (:final file, :final stat)) {
      final now = file.statSync();
      if (now.modified == stat.modified && now.size == stat.size) {
        await file.delete();
      }
    }

    final written = _latest(
      testType,
      Directory(testType.testCacheOf(packageRoot)),
    );
    if (written == null) return;
    final kept = File(p.join(path, testType.name, p.basename(written.path)));
    // A seeded package compiled its tests anew: they replace the store's, once
    // per run, so the store follows source and SDK changes.
    if (!kept.existsSync() || (seeded != null && _refreshed.add(kept.path))) {
      await _copy(written, kept.path);
    } else {
      // Marks the options as used last.
      kept.setLastModifiedSync(DateTime.now());
    }
  }

  /// The compiled tests in [directory] modified last.
  static File? _latest(TestRunType testType, Directory directory) {
    if (!directory.existsSync()) return null;
    return maxBy(
      directory.listSync().whereType<File>().where(
        (file) => testType.isTestCache(p.basename(file.path)),
      ),
      (file) => file.lastModifiedSync(),
    );
  }

  /// Copies [file] to [target] through a temporary file, so a package never
  /// starts from a partial copy.
  Future<void> _copy(File file, String target) async {
    await Directory(p.dirname(target)).create(recursive: true);
    final temporary = File(
      p.join(
        p.dirname(target),
        '.${p.basename(target)}.${pid}_${_copies++}.tmp',
      ),
    );
    try {
      await _copyFile(file, temporary.path);
      await temporary.rename(target);
    } finally {
      if (temporary.existsSync()) await temporary.delete();
    }
  }

  static int _copies = 0;

  /// Copies [file] to [target]. On macOS, `cp -c` clones it instead, so both
  /// share their blocks until one is written, and copies it where the file
  /// system can't clone.
  Future<void> _copyFile(File file, String target) async {
    if (!_isMacOS) {
      await file.copy(target);
      return;
    }
    final runProcess = ProcessOverrides.current?.runProcess ?? Process.run;
    final result = await runProcess('cp', ['-c', file.path, target]);
    if (result.exitCode != 0) {
      throw FileSystemException('cp -c failed: ${result.stderr}', file.path);
    }
  }

  static Future<T?> _attempt<T>(Future<T?> Function() action) async {
    try {
      return await action();
    } on IOException {
      return null;
    }
  }
}
