---
module: ci-workflows
applies_to: workflow YAML, local actions, scripts, artifact consumers and reusable workflows
owner: CI maintainers
guideline: https://docs.github.com/en/actions/reference/security/secure-use
---

# Ci Workflows

### CI-1 | active | blocker

Trace untrusted content through checkout, scripts, local actions or artifacts to actual execution with secrets or write access. Prove both execution and privilege. For production review restrict origin and main target before checkout and use the trusted event commit (`github.sha` on pull_request_target). Treat head content as data.

Pass: The trusted event commit runs tools that only read the patch.

Check: A privileged job executes a script from an untrusted PR artifact.

### CI-2 | active | suggestion

Compare each effective job grant against actual operations. Check inherited settings and event restrictions. Consider OIDC id-token write separately. Keep review read-only and grant pull-requests write only to a trusted publisher. Merge CI-4.

Pass: Only the publisher has comment write access.

Check: A read-only analysis job receives unused write permissions.

### CI-3 | active | suggestion

Trace outside text into executable Bash or github-script syntax. Pass it through an intermediate environment variable with quoted expansion, context.payload or process.env. Test punctuation and newlines. Normal event comparisons are fine.

Pass: A title containing quotes and line breaks is treated as data.

Check: A PR body is interpolated directly in a run script.

### CI-4 | active | validation

Resolve permissions per job. A missing workflow-level block alone proves nothing. Record unknown defaults as unverified. Route demonstrated excess to CI-2.

Pass: Every job explicitly limits permissions.

Check: Inherited settings cannot be determined.

### NEW-6 | active | suggestion

Check changed external action references for a full commit SHA from the named upstream. Exclude local references. Retain a version comment and separate upgrades from pinning. Recommend the same for remote reusable workflows. Unconfirmed origin belongs in Validation.

Pass: A local action or upstream-verified commit with version comment.

Check: A new remote action follows a moving tag.
