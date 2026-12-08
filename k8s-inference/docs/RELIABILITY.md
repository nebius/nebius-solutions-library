# Reliability and upgrade contracts

The deployment owner is Terraform (`stack.sh`). Helm owns upstream controllers; the API owns customer model definitions. The platform has no GitOps controller or GitHub deploy key.

## Deploy, change and validate

Follow the root README for bootstrap, credentials and the cloud and platform stages. Chart versions are declared once in `clusters/common/apps/*.yaml`; cluster-specific native values are computed in `stack/platform/stage.tf`. Terraform 1.12+ is required by the shared External Secrets modules.

Before a change, run `make check`. PostgreSQL regression tests run when `TEST_DATABASE_URL` points to a disposable database; CI supplies a PostgreSQL service. These checks create no cloud resources.

Review the plan for every cluster. Do not accept unexpected database, volume or bucket replacement. Publish changed platform images before applying their version tags. CRD-bearing charts precede dependent charts through explicit Terraform waves.

## Model updates and recovery

`POST /v1/models`, `PUT /v1/models/{id}` and `DELETE /v1/models/{id}` require an admin key and the control API. A write commits the definition, monotonic history and a pending deployment record in one transaction before contacting a worker. The API attempts deployment immediately; a response with `pending: true` means the desired definition was saved and deployment will be retried every 15 seconds. Multiple API replicas serialize reconciliation through a database advisory lock.

Retries render the same endpoint objects, certificates and LiteLLM groups. Old regions remain in the cleanup record until the change completes. A concurrent newer generation cannot be removed by an older reconciliation. Deleting and recreating an ID continues its version history. Send `If-Match: <version>` with replace/delete to reject a stale edit with 409.

Inspect API logs and the `model_changes` table for queued errors. Restoring worker access allows reconciliation to resume; no manual catalogue edits or database rollback are needed. The built-in classes remain read-only (409 on writes).

Jobs use Kubernetes Jobs or JobSet. An idempotent replay repairs a missing per-operation PVC or Secret; reusing the key with a different rendered job returns 409. A resumed run remains in the original region so its checkpoint volume is available. PVC contents survive pod preemption but not deletion of the volume; local NVMe scratch is disposable. Attempt records and outputs are uploaded to the tenant's Object Storage bucket.

## Accounting and budgets

The fleet database owns the keys (`keys`: tenant, role, budget, spend, models, expiry, block flag; `services/api/keys.py`) and the GPU ledger; the API checks a key against it on every request (the regions' gateways ask it through ext-auth). LiteLLM holds a mirror of every tenant key for its OpenAI route and accounts the calls that enter through it (tokens, its own `max_budget` and `rpm_limit`) on that mirror; those counters are not added to the platform's spend. LiteLLM's upstream chart owns that mirror, its token accounting, its database migrations and proxy budgets. Its two replicas share the existing gateway Redis service. Redis uses a persistent AOF, TTL-based eviction when its memory limit is reached (every counter carries a TTL; a failed write would make LiteLLM fail closed) and namespace-restricted ingress. LiteLLM 1.104.0 fails closed on budget checks when Redis is down; its rate limits then stay per pod (the fail-closed rate-limit setting exists only in later releases). Database-authoritative budget enforcement and fail-closed rate-limit enforcement are enabled. Redis remains one replica: an outage can reject proxy traffic until recovery rather than silently bypassing limits. For a strict availability SLO, supply an operated HA Redis service through the native chart values and validate failover.

Completed GPU jobs are charged in the fleet database (`charges`, the billing CronJob on the control cluster). `(region, Kubernetes Job UID)` is the unique charge identity. Insertion of the receipt and the atomic increment of `keys.spend` commit together. Retrying after an annotation failure never charges twice; concurrent charges and admin edits cannot overwrite one another. A charge of a key revoked meanwhile stays in the ledger under the key's hash and the run counts as billed. The Job annotation is a display receipt, not the deduplication authority. Unknown prices or an unavailable database defer accounting with an error. Nothing reads or writes LiteLLM's tables: a LiteLLM upgrade needs a proxy smoke test and the key drills, no schema check.

Jobs snapshot regional pool rates at submission, including explicitly configured model prices. Attempt records include the admitted pool, so API-created GPU jobs retain a price after model edits/deletion. Legacy jobs without snapshots use their catalogue's regional price. GPU usage is charged after completion; this is metering, not a reservation system or a hard cap on already running work. API authorization caches key state for a short configurable interval (`AUTH_CACHE_S`).

## Secrets and TLS

Use `env_secrets: ["app-credentials"]` in a model definition to reference workload Secrets. Endpoint Secrets live in `models`, and run Secrets live in the tenant namespace. The optional `secrets.workload_secrets` map synchronizes a SecretStash secret to each fleet cluster. Use a target Secret name that the platform does not already manage.

The target namespace must exist on every target cluster before sync is enabled, or be created by the workload secret entry. For a namespace owned by a tenant chart, apply the tenant first and leave `create_namespace = false`. Set `create_namespace = true` only when the workload secret entry owns the namespace.

**Credentials-based authentication.** Set `secrets.mysterybox_credentials_secret` to the name of a Kubernetes Secret containing `subject-credentials.json` in each target namespace. Create it out of band before enabling the workload secret entry. ESO chart `2.2.0` remains the default.

**Workload identity.** Set `secrets.external_secrets_chart_version = "2.15.0"` and add `federated_service_accounts` to the workload secret entry. Use the platform target IDs from `./stack.sh clusters` as keys, including `control` for a dedicated control cluster. Each value is an existing Nebius IAM service account ID in that target cluster's project. Use a dedicated account for each source secret and grant it `mysterybox.payload-viewer` on the entry's exact `secret_id`. A target omitted from this map uses the credentials Secret. To use only federation, supply accounts for every target. See the example in `terraform.tfvars.example`.

The platform stage creates the IAM federated credential for that cluster's MK8s OIDC issuer and a dedicated Kubernetes service account per workload secret. The platform deployer needs permission to manage federated credentials in each selected cluster's project. ESO can request tokens for the reader account through a namespace-scoped Role. Use a namespace whose workload creators are trusted with that account's access, or restrict its use through admission policy. The pinned chart installs compatible CRDs and disables its broad TokenRequest grant. On a fresh cluster, set the chart version and apply the platform with an empty workload secret map first. Configure the map after the namespaces and CRDs are available.

**Migration.** Before upgrading a shared ESO release, add the scoped TokenRequest permissions any other token-based stores will need when the broad grant is disabled. Upgrade the chart and wait for its CRDs before switching stores to federation. Keep the workload secret map key, `namespace`, `create_namespace`, and target name stable. Review each platform plan for a store update in place and creation of the federation and RBAC resources. Keep the credentials Secret and key available until the live store reports `Valid` with `auth.workloadIdentity` and a fresh sync succeeds.

The lab verified a staged ESO `2.2.0` → `2.10.0` → `2.15.0` upgrade on MK8s `1.36.6`. The fleet defaults to Kubernetes `1.35`, which passed Helm rendering with ESO `2.15.0`. Rehearse the operator upgrade and confirm both auth modes on a non-production cluster running your fleet's Kubernetes version before rollout. The upstream ESO `2.15` test matrix lists Kubernetes `1.37`. [ESO support and upgrade guidance](https://external-secrets.io/latest/introduction/stability-support/)

**Rollback to credentials.**

1. Confirm a valid Nebius service account key and its bootstrap Kubernetes Secret are available in the target namespace. Recreate them out of band if needed. The Secret must contain `subject-credentials.json`.
2. Set `secrets.mysterybox_credentials_secret` to that Secret's name before removing the affected cluster from the entry's `federated_service_accounts` map. Keep chart `2.15.0` and its CRDs.
3. Review the platform plan for an in-place store update and removal of its federated credential and reader RBAC. After applying, confirm `auth.serviceAccountCredsSecretRef`, an advancing ExternalSecret refresh time, and the same target Secret UID. The [module verification commands](../../modules/external-secret-mysterybox/README.md#migrate-or-roll-back-an-existing-store) show how to check those values.

Generated infrastructure credentials still appear in sensitive Terraform state (the managed PostgreSQL bootstrap password among them, `stack/cloud/database.tf`; it moves to a write-only attribute once the Nebius provider offers one for `bootstrap.user_password`, Terraform 1.11+ ephemeral values). Restrict and encrypt the remote state bucket, retain recoverable versions, and limit its operators. SecretStash payloads stay outside model definitions and Terraform values. Literal environment values are accepted for ordinary configuration; secrets belong in Secret references. Only admins can read full model specs/history.

Database clients verify the server certificate and hostname against the Nebius MSP CA, which the platform stage fetches from `storage.eu-north1.nebius.cloud/msp-certs/ca.pem` and mounts as `/etc/ssl/msp/ca.pem` (no system bundle carries it; without it the connection fails with `certificate verify failed`). The API's own HTTPS clients (the regions' gateways, LiteLLM) read the optional bundle through `SSL_CERT_FILE`. `trust_bundle_pem` optionally supplies a complete PEM trust bundle, mounted over the image's system CA bundle for the API, billing, database bootstrap and LiteLLM. It must include both public roots and any private roots needed by the fleet. There is no TLS verification bypass.

Public gateways use configured DNS and cert-manager ACME. Internal gateways require `edge.domain`, `edge.private_ca_secret` (`tls.crt`/`tls.key` in `cert-manager`) and the fleet trust bundle. They use a private CA ClusterIssuer and do not install public ACME issuers. Clients/browsers must trust that CA. See `EDGE.md`.

## Storage, backups and monitoring

Managed PostgreSQL contains both `platform` (models/history/pending changes, keys, GPU charges) and `litellm` (LiteLLM's mirror of the keys and its own spend). Back up and restore them together with the matching LiteLLM master/encryption credentials. Practice a restore to an isolated environment before a production launch; database backups do not back up checkpoint PVCs or image/weights caches.

Loki uses a separate Object Storage bucket per cluster, native chart S3 settings and the existing operations S3 identity. Compactor retention follows `observability.loki_retention_days`; its PVC holds working data rather than the only copy of logs. Existing fleets with filesystem-backed Loki must migrate old data or retain the old schema/storage for its retention period before changing the schema; switching the store in place does not copy historical logs.

Prometheus, Alloy, DCGM and OpenCost remain upstream charts. Clients read endpoint and run monitoring through the API; Grafana remains available to operators. Alert rules and dashboards are in `charts/platform/templates/observability`.

The cost dispatcher keeps two ranking replicas and reuses Kubernetes-client leader election. Only the elected replica nominates workloads or changes worker PVCs. Losing renewal terminates that process; Kubernetes restarts it. Freshness probes remove stale ranking replicas from service. Prices and checkpoint-aware placement remain custom because the built-in MultiKueue dispatchers do not implement all these policies.

Spot-node recovery and credential rotation remain in `services/ops`. Review their logs, stale key/rotation alerts and worker token expiry. Growing shared weights or image-cache volumes must be planned through the existing volume owner; do not recreate a PVC to resize it.

## Release acceptance and destruction

Local/CI validation is necessary but does not prove a fresh Managed PostgreSQL deployment, real certificate issuance, MultiKueue failover, GPU preemption/resume or backup restoration. Run those integration drills on a non-production fleet before a customer production release. Also complete the organization's security review and agree an availability SLO.

After a real deployment, verify unauthorized/forbidden endpoint calls, allowed-key HTTP/WebSocket traffic, scale from zero, pending regional recovery, one charged/retried GPU operation, dispatcher leader replacement, Redis failure behavior, TLS rejection of an untrusted CA, log persistence and database restore.

`protect_data` controls the wrapper's destruction guard. Destruction can remove tenant artifact/log buckets and databases. Export required data and backups first; confirm the generated plan and bucket cleanup behavior. See the root README for the exact commands.

## Upgrades

At every start the control API queues a no-op change for each model that has none pending, and the reconciler re-renders every endpoint and run class once (server-side apply, idempotent). Objects a release renders and the previous one did not, such as the per-endpoint `SecurityPolicy` that replaced the namespace-wide key check, therefore exist after the upgrade without an admin re-saving every model.
