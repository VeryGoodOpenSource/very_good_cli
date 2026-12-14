part of 'coverage.dart';

List<Glob> _parseExcludeGlobs(String? excludeFromCoverage) => [
  for (final pattern in (excludeFromCoverage ?? '').split(_whitespace))
    if (pattern.isNotEmpty) Glob(pattern),
];

final _whitespace = RegExp(r'\s+');
