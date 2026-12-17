---
module: api-urls
applies_to: any added or changed line in `.tf`, `.tfvars`, `.sh`, `.md`, `.yaml`, `.yml`, `.json` files (provider blocks, CLI profiles, scripts, docs)
---

# API URLs (deMANization)

The public Nebius API is the global `api.nebius.cloud`: no region prefix and no explicit `:443`.

## Rules

### URL-1
- level: fail
- open: no
- flag: a hardcoded regional API endpoint, such as `api.eu.nebius.cloud`, `api.us.nebius.cloud` or `api.eu-north1...`.
- evidence: the exact line that holds the endpoint.
- fix: use the global `api.nebius.cloud`, with no region and no `:443`.

### URL-2
- level: fail
- open: no
- flag: an internal or private endpoint in the public library: `api.nbcloud.net`, `api.private-api.*`, `*.nbhost.net`, `*.nebius.dev`.
- evidence: the exact line.
- fix: remove it and use the public endpoint.

### URL-3
- level: fail
- open: no (the rule fails; only the exact replacement is still to confirm)
- flag: a host that points at MAN, for example `mirror.eu.nebius.cloud`.
- evidence: the exact line.
- fix: use `mirror.us.nebius.cloud` or `artifacts.nebius.cloud/...`; say that the exact replacement is not confirmed.

### URL-4
- level: warn
- open: yes (`auth.nebius.com` may be the global one)
- flag: a regional federation or auth host, such as `auth.eu.nebius.com`.
- evidence: the exact line.
- fix: check whether a global auth host applies.

### URL-5
- level: warn
- open: yes (the recommended global URL is unknown)
- flag: a Terraform provider source URL that contains a region, such as `terraform-provider.storage.eu-north1.nebius.cloud`.
- evidence: the exact line.
- fix: ask the owners for the global URL.

### URL-6
- level: warn
- open: no
- flag: a regional endpoint with a nearby comment that justifies it; or a comment that contradicts the change (for example a comment about the EU control plane next to a global URL).
- evidence: the endpoint line and the comment line.
- fix: remove or update the stale comment, or confirm the justification.

### URL-7
- level: warn
- open: no
- flag: global and regional endpoints mixed within the same PR.
- evidence: one line of each kind.
- fix: use the global endpoint everywhere in the PR.

## Notes
Judge only lines the PR adds or changes. A global URL change that is correct passes with no finding.
