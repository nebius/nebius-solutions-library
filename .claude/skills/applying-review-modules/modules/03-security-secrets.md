---
module: security-secrets
applies_to: every added or changed line in every file
---

# Security and secrets

Never invent a secret. Quote a secret only as file, line and its first four characters.

## Rules

### SEC-1
- level: fail
- open: no
- flag: a newly added token, key, password, private key, kubeconfig, real `.tfvars` content, a default value that holds a credential, a personal identifier or a customer name.
- evidence: file, line and the first four characters only, never the full value.
- fix: remove it, rotate it if it was real, and read it from a variable or a secret store.

### SEC-2
- level: warn
- open: no
- flag: `curl | sh`, an image tagged `latest`, or world-writable permissions with no justification.
- evidence: the exact line, with any secret masked.
- fix: pin the version, check what is piped, or tighten the permissions.

### SEC-3
- level: fail
- open: no
- flag: a Nebius resource identifier the PR introduces, in the form `<resource-type>-e0<base36>` with 14 to 24 characters after `e0` (types such as tenant, project, serviceaccount, computeinstance, computefilesystem, computedisk, computeimage, vpcnetwork, vpcsubnet, vpcallocation, mk8scluster, mk8snodegroup, registry, group, iam-…). It is a finding even in a comment, a commit message quoted in a README, a `default =` in `variables.tf` or a test fixture. It is not a finding when the same value is already in the merge-base copy (the CI sandbox identifiers in the CI workflow and the example `terraform.tfvars` files several directories commit on purpose), or when it is a placeholder: the same suffix reused across different resource types (`tenant-e00r7z9vfxmg1bk99s`, `project-e00r7z9vfxmg1bk99s`). Ordinary hyphenated words such as `group-membership`, `project-id` and `tenant-id` never match, because the pattern needs `e0`.
- evidence: file, line and the identifier's first four characters only. Confirm it is new by searching the merge-base copy first.
- fix: take it out of the file, read it from a variable the user supplies in their own `terraform.tfvars`, with no default.

### SEC-4
- level: fail
- open: no
- flag: a newly added credential: a Nebius IAM token (`ne1…`), a service-account key object (with `private_key`, `subject_id` or an `id` of `serviceaccount-…`), an AWS or S3-compatible access key (`AKIA`, `ABIA`, `ACCA` followed by 16 characters, or a 40-character secret next to `secret_access_key`), a private key block, a Terraform Cloud token (`….atlasv1.…`), or a generic assignment of `token`, `secret`, `password` or `api_key` to a long literal string.
- evidence: file, line, the kind of secret and its first four characters only.
- fix: remove it, rotate it if it was real, and read it from a variable or a secret store.

### SEC-5
- level: fail
- open: no
- flag: an added file that should never be committed: `*.tfstate`, `*.tfstate.backup`, `*.tfplan`, `terraform.tfplan`, `*.auto.tfvars`, `.env`, `.envrc`, `*.pem`, `*.key`, `*.p12`, `*.pfx`, `id_rsa`, `id_ed25519`, `credentials.json`, `sa-key.json`, anything under `.nebius/`, `.npc/` or `.kube/`; and a kubeconfig under any name, recognised by its content (added lines such as `apiVersion: v1` with `kind: Config`, `current-context:`, `certificate-authority-data:` or `client-key-data:`) because a real leak arrived as `kube.conf`. A committed kubeconfig is a blocker even with no token in it: it carries the cluster ID, the CA certificate, internal host names and often the author's home path and user name. A new `terraform.tfvars` is fine when its values are placeholders and a blocker when it carries real identifiers, keys or a customer's naming. State is always a blocker, because it holds every attribute of every resource, sensitive ones included.
- evidence: the file name and, for content matches, the line, with any secret cut to four characters.
- fix: remove the file from the PR, rotate anything it held, and add it to `.gitignore`.

### SEC-6
- level: fail
- open: no
- flag: customer or internal identity in a public example: a customer name in a directory, resource or variable name, a `description` or a comment; a personal e-mail address (especially `@nebius.com`) in `labels`, `tags`, `owner =` or an SSH key comment; an internal-only URL (Grafana, Confluence, Jira, an internal wiki, anything behind SSO); or a real public IP address or CIDR outside the private ranges (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, `100.64.0.0/10`, `127.0.0.0/8`) and the documentation ranges (`192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24`). A regex cannot tell a customer's office address from a documentation range, so an address you cannot place is reported as not verified. Public hosts the examples legitimately use (`docs.nebius.com`, `api.nebius.cloud`, `cr.nebius.cloud`, `storage.<region>.nebius.cloud`) are never a finding here; whether they are the right host belongs to the API URL and Terraform modules.
- evidence: file, line and what kind of identity it is.
- fix: use `example`, `demo` or `training`, or read it from a variable.

### SEC-7
- level: warn
- open: no
- flag: an SSH public key committed with a comment that names a person. It is not a secret, but it identifies an engineer and pins the example to one laptop.
- evidence: file, line and the key type only.
- fix: read it from a variable, or from `file(var.ssh_public_key_path)`.

## Notes
Security posture is out of scope: `0.0.0.0/0` rules and public-by-default resources are a deliberate choice in several examples and are reviewed separately. A value already in the merge-base copy is the repository's own content and is never the PR's finding.
