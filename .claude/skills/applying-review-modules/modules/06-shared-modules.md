---
module: shared-modules
applies_to: added, changed, moved or deleted modules, local callers and upgrades
owner: Terraform module maintainers
guideline: https://developer.hashicorp.com/terraform/language/block/module
---

# Shared Modules

### MOD-1 | active | blocker

Resolve local sources relative to every calling module in the proposed tree, including callers outside the diff and CI. Compare with the merge base. Follow removed or renamed inputs, outputs and nested fields. Anchor deletions on the old side and cite every broken use. Exclude removed and fixed callers. Migration notes cannot repair invalid calls.

Pass: All affected callers were updated or removed.

Check: A deleted output is still referenced by an unchanged solution.

### MOD-2 | active | blocker

For each new required input, removed default or required nested field, list every remaining call missing it in one finding. Resolve relative paths and optional fields. Accept compatible optional additions.

Pass: An optional input has a compatible default.

Check: Removing the default leaves two callers without an argument.

### MOD-3 | active | suggestion

Include NEW-5. Compare the same inputs before and after, including overrides. Identify affected callers or versions, behavior change, action or why none is needed, and a safe plan check against existing state. Give both addresses only for moves. Use regression only for demonstrated failure without migration guidance.

Pass: All callers explicitly override the changed default.

Check: Users relying on the default face an unexplained upgrade impact.
