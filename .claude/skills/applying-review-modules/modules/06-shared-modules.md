---
module: shared-modules
applies_to: any added, changed, renamed or removed file under a `modules/` directory
---

# Shared modules

`modules/` is shared: several examples call it (find the callers by searching the repository copies for the module's path in `source = "...modules/<name>"`), and the repository's CI runs them when `modules/**` changes. Read the CI workflow's `paths:` filter in the repository copy for the current list of callers instead of assuming it.

## Rules

### MOD-1
- level: fail
- open: no
- flag: a module input or output the PR removes or renames, while a caller still sets or reads it. Name every caller that breaks.
- evidence: the removed or renamed line, and one line from each broken caller.
- fix: keep the old name for a release with a deprecation note, or change every caller in the same PR.

### MOD-2
- level: fail
- open: no
- flag: a new required variable (no default) in a module that has existing callers which do not set it.
- evidence: the new variable's lines, and one caller that does not set it.
- fix: give it a default, or add it to every caller in the same PR.

### MOD-3
- level: warn
- open: no
- flag: a change to a module's default behaviour (a changed default, a tightened match, a narrowed lookup) that existing callers will pick up with no migration note.
- evidence: the changed line and the behaviour at the merge-base.
- fix: add a migration note, or keep the old behaviour behind a variable.

## Notes
An added optional variable with a sensible default is fine and is never a finding. When a PR changes only a module and no caller, say in the validation section which callers you searched.
