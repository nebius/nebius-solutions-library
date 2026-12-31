---
module: security-secrets
applies_to: every change, including defaults, comments, renamed files and fixtures
owner: Security maintainers
guideline: https://docs.github.com/en/code-security/secret-scanning/introduction/about-secret-scanning
---

# Security Secrets

### SEC-2 | active | suggestion

Check floating images (latest or missing tag without a digest), installer origin and integrity, and excessive write permissions independently. Identify the affected file, writers and runtime impact. A documented official CLI pipeline alone is insufficient. Merge overlaps with TF-12.

Pass: An image tagged latest is also pinned by digest.

Check: An unpinned image changes on restart.

### SEC-3 | active | blocker

Confirm a disclosure of private deployment data before blocking a resource identifier. Compare the old use and new destination. Accept documented synthetic fixtures and placeholders. Send ambiguous ownership to Validation without quoting the ID. Prefer user input or a clear placeholder.

Pass: An explicitly synthetic test project.

Check: A private deployment identifier is confirmed in public setup instructions.

### SEC-4 | active | blocker

Cover new credentials including defaults, IAM and access tokens, service account keys, password literals and private keys. The full scan happens independently before the model. Report only credential type, safe path, line and remedy. Revoke or rotate first, remove from Git and use a secret store. Never include a fragment.

Pass: A reference to a secret store.

Check: A literal credential is supplied as a default.

### SEC-5 | active | blocker

Inspect content and purpose even after a rename. Actual state, saved plans, private keys and live kubeconfigs require removal from Git and ignore rules. Assess exposure and merge credential rotation under SEC-4. A filename, single YAML field or certificate alone is insufficient.

Pass: A sanitized kubeconfig template or public certificate.

Check: A live kubeconfig committed under an unrelated name.

### SEC-6 | active | blocker

Confirm private personal or customer data, including identifying SSH comments. Allow documented examples and documentation IP ranges. Names, ordinary IPs and public keys alone are insufficient. Ask a reviewer about uncertain ownership in Validation without reproducing values. Prefer neutral placeholders or a user-supplied key path. Only private keys require SEC-4. Required internal links belong to URL-2.

Pass: A documentation IP and neutral SSH comment.

Check: An SSH comment exposes a confirmed private identity.
