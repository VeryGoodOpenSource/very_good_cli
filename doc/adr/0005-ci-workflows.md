# 5. CI workflows

## Context

Some settings in `.github/workflows` look arbitrary but were chosen on purpose.

## Decision

- `very_good_cli.yaml` runs the CLI's own suite with `test_optimization: false`,
  as CI did before it moved to the shared workflow.
- It runs the cognitive complexity check only on `ubuntu-latest`, so the
  matrix jobs do not race on the sticky PR comment.
- `check_links.yaml` passes `--root-dir site/static` so lychee resolves the
  root-relative paths (such as `/img/...`) of the Docusaurus docs. Virtual
  category pages (`/docs/category/...`) are excluded in `.lycheeignore`.
- `pub_publish.yaml` needs `id-token: write` to publish to pub.dev with OIDC,
  and runs on tags that match the `v{{version}}` pattern set on pub.dev.
- `spdx_license_bot.yaml` runs on a weekday schedule. It should run on every
  commit to [spdx/license-list-data](https://github.com/spdx/license-list-data),
  but GitHub cannot trigger a workflow from another repository
  ([discussion](https://github.com/orgs/community/discussions/26323)).

## Consequences

- The pub.dev tag pattern and this workflow's tag filter have to change
  together.
