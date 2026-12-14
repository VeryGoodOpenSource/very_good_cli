# 3. How the MCP server runs commands

## Context

`very_good mcp` exposes CLI commands as MCP tools over stdio. Clients decide
what to do next from a structured JSON payload, and the commands were written
for a terminal, not for a server.

## Decision

### Running a command

- A run switches the real `Directory.current` to its `directory` and restores
  it afterwards. The commands find their package from the process working
  directory and start subprocesses there, which an `IOOverrides` override would
  not reach.
- Because the working directory is global and the transport can deliver
  requests concurrently, a `Lock` keeps at most one run in flight.
- The mason `Logger` is built inside the zone that captures output, or its
  output would bypass the capture.
- Every thrown object is caught, including an `Error` such as the `StateError`
  mason throws when it prompts without a terminal. Anything that escaped would
  reach the transport, which answers with a raw stack trace instead of the JSON
  payload.
- A short summary of each failure goes to the real stderr. The stdio transport
  forbids anything but JSON on stdout, so stderr is free for diagnostics.
- Each tool validates its own arguments, so a mismatch is reported with the same
  payload as any other failure.

### Classifying failures

- Exit codes follow the sysexits conventions of `package:io`. An unknown code
  is a business failure, the safest default for an outcome that cannot be
  blamed on a transient failure or bad input.
- Only network and timeout exceptions are transient, so a deterministic error
  is never reported as worth a retry.
- A banned license exits with `ExitCode.config`, like an invalid configuration,
  but the arguments were valid and the check did its job, so it is a business
  failure. Failing tests take precedence over an unmet coverage threshold as the
  reason, since they are what to fix.

### `create`

- A project directory that exists and is not empty is refused up front: mason
  would prompt to overwrite a changed file, and the server has no terminal to
  answer it. A relative `output_directory` resolves against the directory the
  server was started in, like `-o`.
- `docs_site` does not get `--workspace`, because it does not mix in
  `Workspace` and rejects the flag.

### `test`

- The package to test is the working directory of the run, not a positional
  target.
- `timeout_seconds` is enforced by the runner, not forwarded: `dart test`
  rejects `--timeout`, and the per-test timeout of `flutter test` does not fire
  when a test awaits a future that never completes, the hang the budget exists
  to bound. When the budget runs out, the runner sends a `SIGINT` through
  `ProcessSignalOverrides`, which only checks that `sigintStream` is not null;
  an empty stream is enough.
- `check_ignore` is only forwarded with `dart`, because only
  `very_good dart test` defines `--check-ignore`; `very_good test` exits with 64
  on it.
- Test paths go last, after `--`, so they are parsed as `rest` and a path that
  starts with `-` is not read as an option.

## Consequences

- Tool runs never overlap, so a slow run delays the next one.
- Adding a tool means validating its arguments in the tool and returning the
  shared failure payload.
