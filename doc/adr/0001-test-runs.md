# 1. How `very_good test` and `very_good dart test` run tests

## Context

The test commands wrap `flutter test` and `dart test`, bundle test files with
the test optimizer, split them into shards, collect coverage, and stop when they
get a `SIGINT`. Several of these choices are not visible from the code alone.

## Decision

### Sharding

- Sharding splits the files the optimizer bundles, so it needs the optimizer
  and is refused with `--no-optimization`, `--platform`, `--update-goldens`, or
  explicit test files.
- `--min-coverage` cannot be combined with sharding. One shard covers a
  fraction of the code, so its coverage says nothing about the whole suite:
  merge the lcov files of every shard and check the threshold in a separate
  job. For the same reason a `min_coverage` from `very_good.yaml` only applies
  to runs without shards.
- Every shard leaves an lcov report, empty when it holds no tests or when every
  one of its tests was filtered out, because the merge step expects one report
  per shard.
- Exit code 79 is what `dart test` and `flutter test` report when no test ran,
  for example because `--exclude-tags` filtered them all out. In a shard that
  is expected, so it counts as a success.
- Only a successful run is expected to leave coverage behind. One that was
  interrupted or failed may not have run any test.

### Concurrency

- `dart test` defaults to half the available cores, so the concurrency of 1
  that `--platform` runs document is passed as `-j 1` explicitly.

### Cancellation

- `SIGINT` reaches the runner through a broadcast stream, which does not replay
  events to late listeners. A `SIGINT` sent while a package was still being
  prepared (cleaning coverage, applying the optimizer) would be lost, and the
  test process would start and never be stopped. The runner checks the sticky
  `isSigintEmitted` flag before it starts a test process, and before it moves on
  to the next package of a recursive run.
- Packages of a recursive run are tested one after the other, in an order
  sorted the same way on every platform (Linux and macOS list directories in
  different orders). `sortedPubspecs` is separate from `runWhere` so callers can
  stop between packages instead of starting the next future eagerly, as `.map`
  would.

### Test optimizer

- A load failure in an optimized run points at the generated bundle, which is
  deleted when the run ends. The reporter shows the bundle's `test` directory
  instead, so the path still names something that exists.

## Consequences

- CI that shards a suite has to merge coverage and enforce the threshold
  itself.
- Code that starts test processes has to check `isSigintEmitted` first, not
  only listen to `sigintWatch`.
