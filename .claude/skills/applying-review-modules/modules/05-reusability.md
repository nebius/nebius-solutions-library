---
module: reusability
applies_to: any added or changed `.tf`, `.sh` or README file in a solution folder
---

# Reusability

## Rules

### REU-1
- level: warn
- open: no
- flag: a value that should be a variable but is hardcoded in the solution (names, sizes, regions, IDs).
- evidence: the exact line.
- fix: add a variable with a sensible default.

### REU-2
- level: note
- open: no
- flag: steps in a README or script that cannot be run in the order given.
- evidence: the lines where the order breaks.
- fix: reorder, or state the prerequisite.
