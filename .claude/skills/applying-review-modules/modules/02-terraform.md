---
module: terraform
applies_to: Terraform roots, modules, tfvars, examples, tests, templates, setup scripts and workflow inputs
owner: Terraform maintainers
guideline: https://developer.hashicorp.com/terraform/language
---

# Terraform

### TF-1 | active | validation

Use only the reviewed SHA’s Static checks / Terraform fmt result from `pr.json`. Record Not run when unavailable. CI excludes `k8s-inference/terraform.tfvars.example`. Never infer validation or formatting from appearances.

Pass: A different SHA has a failing check.

Check: A matching failed check appears in Validation.

### TF-2 | active | suggestion

Check origin, explicit source and compatible version constraint per root for new external providers, including `nebius/nebius`. Allow minimum versions in reusable modules and Terraform built-ins. Assume no repository-wide allowlist, version floor, filename, placement or lint requirement. Merge legacy sources into URL-5.

Pass: A reusable module sets an appropriate minimum in providers.tf.

Check: An external provider has no source or version constraint.

### TF-6 | active | suggestion

Resolve a new explicit API domain including interpolation. Prefer default resolution or the global endpoint for unnecessary EU/US overrides in portable solutions. Host suffixes alone do not prove routing. Exempt regional service endpoints and intentional regional use. A proven MAN dependency belongs only to URL-1.

Pass: Intentional regional S3 endpoint.

Check: A portable root unnecessarily forces the EU public API.

### TF-7 | active | suggestion

Trace the selected region to the actual resource. No default region is mandatory. Under STD-1 prefer a current availability link for platform guidance. Under STD-3 ask for the tested region or why testing was skipped.

Pass: The caller deliberately selects a different region.

Check: A resource silently disregards the documented region input.

### TF-8 | active | suggestion

Check the provider version, consumer format and reachability. Prefer bucket `status.domain_name` and `status.region`, the reachable public or private MK8s control-plane endpoint, or existing outputs. Allow bootstrap and backend configuration where these values cannot be read.

Pass: A backend uses a supplied endpoint.

Check: A VM region is used to reconstruct the URL of a bucket in another region.

### TF-9 | active | blocker

Only a demonstrated mismatch with the exact resource contract and selected provider version qualifies. A group membership can have a group parent. A prefix or `v1alpha1` proves nothing. Validate can reject unsupported types but cannot establish remote parent ownership.

Pass: The schema permits a group as parent.

Check: The selected provider demonstrably lacks the declared resource type.

### TF-10 | active | suggestion

Trace matrix, directory, mappings, setup exports, variable files and CLI flags. Cite both the required input and the point where the value is lost. NEW-2 includes an unintended empty value winning over an export after a documented copy or `-var-file`. Check later overrides. Ignore comments, valid sentinels and unloaded examples.

Pass: A renamed input is mapped or a later flag supplies the value.

Check: Copying the example as terraform.tfvars overwrites a required TF_VAR export with an empty string.

### TF-11 | active | suggestion

Follow actual secrets through inputs and outputs. Mark sensitive values and restrict state and saved plan access. Marking a value sensitive does not remove it from state. Escalate proven exposure once via SEC-4 or SEC-5.

Pass: A variable holds only a public key path.

Check: A generated password flows to an unprotected output.

### TF-12 | active | suggestion

Allow explicit chart versions, image tags and digests. Prefer overrides for deployment-specific repositories or settings that prevent reuse. Report floating images only under SEC-2. Respect the paused registry and installer proposals.

Pass: A chart has a fixed version.

Check: A chart silently follows the latest release or an environment-specific repository cannot be overridden.

### TF-13 | active | suggestion

For reproducible builds prefer exact registry module versions and full Git commit refs. Exempt local sources. Check provider compatibility within each root. Do not claim automated enforcement.

Pass: A relative local module source.

Check: A reproducible build depends on a moving Git branch.
