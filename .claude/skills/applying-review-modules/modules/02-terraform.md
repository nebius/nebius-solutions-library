---
module: terraform
applies_to: any added or changed `.tf`, `.tftpl` or `.tftest.hcl` file (TF-1 is judged on `.tf` files only, from the format-check report)
---

# Terraform

## Allowed providers
- `nebius/nebius`
- Providers from the `hashicorp/` namespace
- `gavinbunney/kubectl` (added by the leader 2026-12-08: the repository's examples and modules already use it)
(Draft list: the leader corrects it.)

## Rules

### TF-1
- level: warn
- open: no
- flag: a changed `.tf` file that the format-check report lists as failing `terraform fmt` (2-space indent, aligned `=` within a block). Use the report; never judge formatting by eye. If the report is missing, say the format check was not run and report no format finding.
- evidence: the report's entry and, where visible, the misaligned line.
- fix: run `terraform fmt`.

### TF-2
- level: warn
- open: no
- flag: a `required_providers` entry with no `source`, or with no `version` (the repository's `.tflint.hcl` requires both).
- evidence: the entry's lines.
- fix: add the missing `source` and a version constraint.

### TF-3
- level: warn
- open: no
- flag: a provider source or version outside the allowed providers above. Judge against the list, never from memory.
- evidence: the `source` or `version` line.
- fix: use an allowed provider and version, or ask the owners to extend the list.

### TF-4
- level: warn
- open: yes (`provider.tf` against `terraform.tf` is not settled)
- flag: provider declarations in a file whose name differs from the folder's siblings.
- evidence: the file name.
- fix: follow the sibling solutions' file name.

### TF-5
- level: warn
- open: no
- flag: a hardcoded project or tenant ID or IP address; or an unrelated block (for example a `module` block) in a provider file.
- evidence: the exact line.
- fix: move it to a variable, or to a file that fits the block.

### TF-6
- level: warn
- open: no
- flag: a `provider "nebius"` block with an explicit `domain = "api.<geography>.nebius.cloud:443"`, or an endpoint built by interpolation from `var.region`. The provider resolves its own endpoint, and the global `api.nebius.cloud` is region-aware. An explicit `domain = "api.nebius.cloud"` (global, no region, no `:443`) is not a finding.
- evidence: the `domain` or endpoint line.
- fix: remove the override and let the provider resolve it.

### TF-7
- level: warn
- open: no
- flag: a region written as a literal in a resource body where `var.region` is in scope (whichever region it is; `eu-north1` is the common case); a `variable "region"` whose default is not `eu-west2`; a static region or GPU-platform table added to a README; or a new GPU platform or preset with no word on which region it was tested in. An unfamiliar region string is never a finding, so never validate a region against a list.
- evidence: the exact line.
- fix: read the region from the variable, link the Nebius availability documentation instead of listing regions, and say where a new platform was tested.

### TF-8
- level: warn
- open: no
- flag: an endpoint built by hand where the owning resource exposes it: an Object Storage endpoint or region assembled from `var.region` with `format()` or interpolation instead of the bucket's `status.domain_name` and `status.region`; an mk8s URL built instead of read from `status.control_plane.endpoints`; downstream config that re-derives a value a Terraform output already exposes (two sources of truth). A new `.status.*` reference is checked against a working example in the repository copies, because these paths are nested and easy to get wrong.
- evidence: the line that builds or re-derives the value.
- fix: read it from the resource's `status` or from the existing output.

### TF-9
- level: fail
- open: no
- flag: `parent_id` and `tenant_id` swapped (`parent_id` is the project ID, `tenant_id` is the tenant); or a resource type without the version segment, since `nebius_<service>_v1_<resource>` is the form (for example `nebius_mk8s_v1_cluster`), and a type without `_vN_` does not exist.
- evidence: the line that wires the ID or names the type.
- fix: swap them back, or add the version segment.

### TF-10
- level: warn
- open: no
- flag: a new example under a directory the repository's CI workflow covers that expects a different variable name for `parent_id` or `tenant_id` than the workflow supplies (read the workflow's `env:` block and `paths:` filter in the repository copy, never from memory).
- evidence: the variable name and the workflow's name for it.
- fix: use the variable names the workflow supplies.

### TF-11
- level: warn
- open: no
- flag: a variable that holds a token, key, password or kubeconfig without `sensitive = true`, or an `output` that exposes a token, endpoint credential or generated password without it. Without it the value shows in plan output and in state in the clear.
- evidence: the variable or output block's lines.
- fix: add `sensitive = true`.

### TF-12
- level: warn
- open: no
- flag: a Helm chart repository or version, a container image repository or tag (test images such as NCCL tests included) or a CLI installer URL written as a literal in a resource body with no variable behind it; a container image from a regional registry host instead of `cr.nebius.cloud`; a CLI installer URL a user cannot override. A literal default inside a `variable` block is fine.
- evidence: the exact line.
- fix: add a variable whose default is the literal.

### TF-13
- level: warn
- open: no
- flag: a `module` block whose `source` is a git URL or registry address without `ref=` or `version`. A local `source = "../../modules/..."` path needs none. Also third-party providers (`hashicorp/helm`, `gavinbunney/kubectl`, `dstaroff/units`) pinned differently from the sibling examples.
- evidence: the `source` line.
- fix: pin it the way the sibling examples do.

### TF-14
- level: note
- open: no
- flag: example code that validates its own inputs and reports every problem in one combined "configuration is invalid" message instead of naming each missing value.
- evidence: the message line.
- fix: report each missing value on its own, naming it.

## Notes
`terraform fmt` and `terraform validate` are judged only through the format-check report (TF-1), never by eye. Judge a version floor by finding the newest floor in the repository copies: a new directory whose `>=` floor is lower than the newest floor already in the repository is a nit (normally copied from an older example).
