---
module: library-standards
applies_to: any PR that adds or changes a solution folder, a README, or the PR description
---

# Library standards and docs

## Rules

### STD-1
- level: warn
- open: no
- flag: a new solution whose README lacks any of: purpose, prerequisites, usage, inputs and outputs, cleanup.
- evidence: the README's added lines, naming what is missing.
- fix: add the missing sections.

### STD-2
- level: warn
- open: no
- flag: a folder or file name that does not follow the sibling solutions' naming.
- evidence: the new name and a sibling's name, if visible in the diff; otherwise say "verify".
- fix: rename to match the siblings.

### STD-3
- level: note
- open: no
- report: in the validation section only, never as a finding, because it points to no file and line in the diff
- flag: a PR description that does not say what changed and how it was tested.
- evidence: the description's text.
- fix: add what and how tested.
