---
module: ci-workflows
applies_to: any added or changed file under `.github/workflows/` or `.github/actions/` (`.yml` or `.yaml`)
---

# CI workflows

A workflow runs with the repository's secrets and a token. Judge the whole file, not only the changed lines: when the diff shows part of a workflow, read the file in the base copy and judge the merged result, and say "verify" for what you cannot see.

## Rules

### CI-1
- level: fail
- open: no
- flag: a workflow triggered by `pull_request_target` (or by `workflow_run` acting on a pull request) that checks out the pull request's own code: `actions/checkout` with `ref` set to `github.event.pull_request.head.sha`, `github.event.pull_request.head.ref`, `github.head_ref` or `refs/pull/*/merge`. The job then runs a contributor's code with the base repository's secrets and a write-capable token, and a fork's pull request needs no approval. A `pull_request_target` workflow that checks out only the base ref and treats the pull request's files as data is not a finding.
- evidence: the `ref:` line and the trigger line; name in the reasoning the later step that runs the checked-out code and any secret or write token in scope.
- fix: trigger on `pull_request` so fork pull requests run with no secrets; or keep `pull_request_target` but check out the base branch and treat the pull request's files as data; or split it into an unprivileged `pull_request` workflow that builds and uploads an artifact and a separate `workflow_run` workflow that deploys the artifact without executing anything from it, with the deploy secret in a protected environment that needs approval.

### CI-2
- level: warn
- open: no
- flag: `permissions: write-all`, or a `permissions` block that grants write on `contents`, `actions`, `id-token` or `packages` where nothing in the workflow's steps needs it. Report `write-all` here, not under SEC-2.
- evidence: the `permissions` line.
- fix: set `permissions: contents: read` at the top and grant only the specific scopes a job needs, at job level.

### CI-3
- level: warn
- open: no
- flag: a value an outside person controls, written into a `run:` script or an `actions/github-script` script with `${{ ... }}`: `github.event.pull_request.title`, `.body`, `.head.ref`, `.head.label`, `github.head_ref`, `github.event.issue.title`, `.body`, `github.event.comment.body`, `github.event.review.body`. The shell runs whatever the text contains.
- evidence: the exact line.
- fix: pass the value in through `env:` and read it as a quoted shell variable.

### CI-4
- level: note
- open: no
- flag: a new workflow file with no `permissions:` key at workflow or job level, so the token's scope depends on a repository setting.
- evidence: the file name.
- fix: add an explicit `permissions:` block with the least access the jobs need.

## Notes
The repository's own `pr-size-labeler.yml` uses `pull_request_target` without checking out the pull request's code; that pattern passes CI-1. A secret reaching a step that runs a script from a same-repository pull request is normal CI and is not a finding by itself; it matters under CI-1 because a fork's pull request can change that script.
