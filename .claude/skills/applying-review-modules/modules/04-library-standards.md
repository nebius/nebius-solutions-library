---
module: library-standards
applies_to: solution docs, links, renamed targets, setup inputs and every PR description
owner: Solutions maintainers
guideline: https://github.com/nebius/nebius-solutions-library/blob/main/README.md
---

# Library Standards

### STD-1 | active | suggestion

For independently deployable solutions check discovery from the root or agreed index, prerequisites, required inputs, deployment, observable success, relevant outputs, cleanup and retained resources (NEW-4). Exempt internal modules and fixtures. For edits check affected steps only. Follow links and generated docs. Flag contradictory instructions once, never historical notes or naming by analogy. Merge NEW-3 and REU-2 overlaps.

Pass: A catalog points through an index to a complete guide.

Check: A new standalone solution lacks a way to confirm success and identify retained resources.

### STD-3 | active | validation

Include NEW-1 in Validation only. Ignore headings and HTML comments. Ask once for the change, user impact or explicit no user-facing change, checks and results or Not run with reason. Testing is optional. Mention tested platform region when relevant.

Pass: Release notes explain no user impact and why tests were skipped.

Check: The PR body contains only headings and template comments.

### NEW-3 | active | suggestion

Check changed relative links and links affected by target moves or anchor changes in the proposed tree. Cite both sides of a demonstrated break. Compare required input names with declarations, examples and setup exports. Accept a documented source or earlier generation step.

Pass: A wrapper creates the documented input before use.

Check: The target moves and an unchanged caller still links to the old path.
