---
module: api-urls
applies_to: service hosts, downloads and links in code, templates, CLI profiles and customer instructions
owner: API and DevTools maintainers
guideline: https://docs.nebius.com/terraform-provider/manage/migrate
---

# Api Urls

### URL-1 | active | blocker

Require a new direct dependency on `api.eu-north1.nebius.cloud` in a portable example AND current evidence that it routes through MAN. Without routing evidence ask for confirmation in Validation. Use the default or `api.nebius.cloud`. Resolve interpolations and merge TF-6. Evaluate each service separately. Regional S3, a mix of domains, migration notes and intentional regional use are fine.

Pass: Global API with regional S3 and the regional PostgreSQL CA.

Check: Portable setup forces the gateway and the current MAN route is confirmed.

### URL-2 | active | blocker

A required public step depends on an employee-only gateway or guide, including `api.nbcloud.net`, `api.testing.nbcloud.net`, `api.private-api.{prod,tst}.man.nbhost.net` or `docs.nebius.dev`. Recommend a verified public equivalent. Exclude endpoints the customer creates. Report once with SEC-6.

Pass: The reader creates a private endpoint before using it.

Check: An internal link previously used only in tests becomes mandatory in a public quickstart.

### URL-3 | active | suggestion

Warn on a new dependency on `mirror.eu.nebius.cloud`. Verify the exact repository, version, failover and independence from MAN before switching. Never automatically substitute the US mirror or an artifacts path.

Pass: A migration note describes the old mirror.

Check: A setup script now depends on the EU mirror.

### URL-4 | paused | suggestion

Allow `auth.eu.nebius.com` and `auth.nebius.com`. Only investigate a particular unsupported login flow with IAM confirmation.

Pass: Both sign-in hosts appear.

Check: A regional login host alone stays silent, including in the built-in pass.

### URL-5 | active | blocker

Match only `terraform-provider.storage.eu-north1.nebius.cloud/nebius/nebius` and `terraform-provider-nebius.storage.ai.nebius.cloud/nebius/nebius` as actual `required_providers` sources. Use `nebius/nebius` with a compatible constraint and follow the provider migration guide for existing state.

Pass: Old source shown only in upgrade instructions.

Check: A new root declares either legacy source.

### URL-8 | paused | blocker

Proposal pending approval. Confirm a required image pull outside MAN from `cr.eu-north1.nebius.cloud`. Verify destination region, image and tag or digest before recommending a local copy or working alias at `cr.nebius.cloud`.

Pass: A MAN-only pull.

Check: Cross-region pull remains silent while paused.

### URL-9 | paused | blocker

Proposal pending approval. Only new CLI installation commands using `storage.eu-north1.nebius.cloud/cli/install.sh` would move to `https://artifacts.nebius.cloud/cli/install.sh`. Exclude migration notes and all other objects.

Pass: The PostgreSQL `msp-certs/ca.pem` path.

Check: The exact old installer path stays silent while paused.
