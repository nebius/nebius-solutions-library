# Adding or changing a check module

A module is one Markdown file in `modules/`. The next review picks it up with no other change.

1. Copy any file in `modules/` and rename it `NN-topic.md`.
2. In the header, set `module` (a short name) and `applies_to` (which files or kinds of change it covers; the review skips the module for PRs it doesn't touch).
3. Add one entry per rule: an ID, a `level` (`fail` becomes a blocker, `warn` a suggestion, `note` a nit), `open` (yes if the rule is still unconfirmed: such a rule never rises above a suggestion), what to `flag`, the `evidence` to quote, and a `fix`. Add a `report:` line only when a finding should appear in one place only (for example `report: in the validation section only`).
4. Never put a secret in a module. Open it as an ordinary PR; modules are read from the base branch, so a change counts only after it is merged.
