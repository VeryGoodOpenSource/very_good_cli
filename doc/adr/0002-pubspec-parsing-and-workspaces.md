# 2. Pubspec parsing and Pub workspaces

## Context

`packages check licenses` reads dependencies from a `pubspec.lock` and from the
`pubspec.yaml` files of a Pub workspace. `create --workspace` adds the packages
it generates to the `workspace:` list of the enclosing workspace.

## Decision

### Small, tolerant parsers

- `pubspec_lock.dart` is not a complete `pubspec.lock` parser. It parses only
  the type and source of each dependency, which is all the license check needs.
- `pubspec_workspace.dart` models only what its two commands need: the root,
  its members, the edit that adds members, and a resolver for the dependency
  types.
- Both classify dependencies with the same `PubspecDependencyType`, so that
  model lives in `pubspec.dart`, which both import, instead of being duplicated
  in the two sibling parsers.

### Resolving dependency types in a workspace

- In a Pub workspace every member shares the root `pubspec.lock`, and that lock
  marks the direct dependencies of every member as `transitive`. Run at the
  root, the license check would find no direct dependencies. The resolver
  rebuilds the types from the dependencies declared in the root and every
  member `pubspec.yaml`. If the workspace cannot be resolved, the check falls
  back to the lock.
- `pubspec_overrides.yaml` replaces the `workspace`, `resolution`, and
  `dependency_overrides` keys of the sibling `pubspec.yaml`, as Pub does. It
  does not merge with them. Other keys in it are ignored. When it cannot be
  parsed, the `pubspec.yaml` is read alone instead of treating the package as
  broken.

### Workspace entries

- A literal path is a glob without wildcards, so one code path matches both.
  Entries are normalized first, because Pub accepts `./packages/*` and
  `packages/a/`.
- A literal entry that matches nothing warns, so typos stay visible. A glob that
  matches nothing, or matches a directory without a `pubspec.yaml`, does not:
  `packages/*` often sits next to documentation or fixture folders, or points at
  an empty `packages/`. A glob match whose `pubspec.yaml` cannot be parsed still
  warns.
- Globbing into a missing directory throws a `FileSystemException`, which counts
  as no match.

### Adding members with `create --workspace`

- The workspace is resolved before anything is generated, so a project that
  cannot join one fails without leaving files behind.
- The generated packages join the workspace before their dependencies are
  installed.
- The list is edited in the file that declares it: `pubspec_overrides.yaml`
  when it sets `workspace:`, `pubspec.yaml` otherwise. An overrides file that
  cannot be parsed is ignored here too.
- An empty list is written inline (`workspace: []`). Appending to it would keep
  every entry on that one line, so it is replaced with a block list instead.

## Consequences

- A malformed overrides file or member pubspec degrades the result instead of
  failing the command.
- New commands that need more of a pubspec extend these models instead of
  adding parsers.
