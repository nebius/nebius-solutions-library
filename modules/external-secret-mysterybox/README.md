# SecretStash External Secrets module

#####################################################################
# NOTE: This is a module and should not be run manually or standalone
#####################################################################

Use this module to give Kubernetes workloads secure access to secrets stored in
Nebius AI Cloud SecretStash. External Secrets Operator (ESO) reads the source
secret and keeps a Kubernetes Secret up to date for the workload.

The module creates an `ExternalSecret` and can create the `SecretStore` or
`ClusterSecretStore` it uses. Terraform manages the sync configuration. The
source secret values stay out of Terraform variables and state.

The Terraform source path remains `modules/external-secret-mysterybox` for
existing callers. The module uses the established `mysterybox_*` arguments
and the ESO CRD's `nebiusmysterybox` provider key.

What this module manages:

- An optional namespace for the ExternalSecret target Secret
- An optional `SecretStore` or `ClusterSecretStore` for Nebius SecretStash
- One `ExternalSecret` that extracts all key/value pairs from one SecretStash
  secret into one Kubernetes Secret
- An optional Kubernetes reader service account and scoped TokenRequest RBAC

What this module does not manage:

- Nebius service account creation
- Nebius SecretStash secret creation
- External Secrets Operator installation
- Nebius IAM federated credentials and SecretStash access grants
- Any consumer-specific wiring beyond exposing the resulting Secret name
- The bootstrap Kubernetes Secret that holds the Nebius Subject Credentials JSON
  used by credentials-based authentication

Creation boundary:

- Provided by the caller:
  - The Nebius SecretStash secret identified by `mysterybox_secret_id`
  - The Nebius service account used by External Secrets
  - The permissions that allow that service account to read SecretStash payloads
  - The IAM trust for workload identity
  - The Kubernetes reader service account and TokenRequest permissions when
    the caller elects to manage them separately
  - The out-of-band bootstrap Kubernetes Secret for credentials-based authentication
- Created by this module in Terraform:
  - The target namespace when `create_namespace = true`
  - The `SecretStore` or `ClusterSecretStore` when `create_secret_store = true`
  - The `ExternalSecret`
  - The reader service account, Role, and RoleBinding when the module manages
    the store and `workload_identity.token_request` is set
- Created and reconciled by External Secrets Operator:
  - The synced target Kubernetes Secret

Inputs:

- `namespace`
- `create_namespace`
- `secret_store_kind`
- `secret_store_name`
- `create_secret_store`
- `api_domain`
- `workload_identity`
- `service_account_credentials_secret_name`
- `service_account_credentials_secret_key`
- `ca_provider_secret_name`
- `ca_provider_secret_key`
- `external_secret_name`
- `target_secret_name`
- `mysterybox_secret_id`
- `mysterybox_secret_version`
- `refresh_interval`
- `creation_policy`
- `deletion_policy`

Outputs:

- `namespace`
- `secret_store_name`
- `secret_store_kind`
- `external_secret_name`
- `secret_name`
- `mysterybox_secret_id`

## Architecture

![Workload Identity Federation on MK8s. ESO gets a short-lived token for its Kubernetes reader service account and exchanges it with Nebius IAM. ESO reads SecretStash and refreshes the Kubernetes Secret without a bootstrap credentials Secret.](../../.assets/secretstash-workload-identity.png)

The `ExternalSecret` tells External Secrets Operator (ESO) which SecretStash
payload to fetch and which Kubernetes Secret to reconcile. With workload identity
enabled, the `SecretStore` identifies the Kubernetes reader service account and
the Nebius IAM service account that ESO should use.

### Why use workload identity

| Concern | Credentials-based setup | Workload identity federation |
| --- | --- | --- |
| First sync | An operator generates a Nebius service account key and creates a bootstrap Kubernetes Secret out of band. | ESO can authenticate on first reconcile once IAM trust and Kubernetes permissions are in place. |
| Credential exposure | The bootstrap Secret contains a private key usable until its IAM authorized key expires or is revoked. | ESO obtains short-lived tokens on demand. The cluster needs no copy of a Nebius service account private key. |
| Scope | SecretStash access follows the IAM roles assigned to the service account associated with the key. | Federation binds the cluster's OIDC issuer and the exact Kubernetes service account. The recommended setup scopes TokenRequest RBAC to that account and the IAM grant to the source secret. |
| Operations | Key rotation requires issuing a replacement and updating the bootstrap Secret. | ESO refreshes its authentication automatically. An unpinned `ExternalSecret` follows the primary SecretStash version on the configured refresh interval. |

ESO writes the application payload to a Kubernetes Secret. Kubernetes RBAC
governs access to that copy, and encryption at rest depends on cluster
configuration. Pods that consume the Secret through environment variables need
a restart to receive a new value. See the
[Nebius SecretStash setup guide](https://docs.nebius.com/mysterybox/kubernetes#set-up-authentication-and-connect-eso-to-secretstash).

## Credentials-based example

```hcl
module "app_secret" {
  source = "../../modules/external-secret-mysterybox"

  namespace                               = "my-app"
  create_namespace                        = true
  secret_store_name                       = "nebius-mysterybox"
  service_account_credentials_secret_name = "nebius-mysterybox-sa-credentials"
  service_account_credentials_secret_key  = "subject-credentials.json"
  target_secret_name                      = "my-app-secret"
  mysterybox_secret_id                    = var.mysterybox_secret_id

  providers = {
    kubernetes = kubernetes
    kubectl    = kubectl
  }
}
```

- If `create_namespace = false`, the target namespace must already exist.

Recommended secret flow:

1. Keep the real secret value in Nebius SecretStash.
2. Use External Secrets to sync that value into Kubernetes.
3. Pass only the resulting Kubernetes Secret name to downstream modules that
   consume Kubernetes Secrets.

This is better than reading the secret value into Terraform variables because it
keeps the secret material out of Terraform plan output, provider configuration,
and most state paths.

Only roots that sync from SecretStash with External Secrets need a
`mysterybox_secret_id` variable. Consumers that use inline credentials
or an already-existing Kubernetes Secret do not need this module at all.

Version behavior:

- If `mysterybox_secret_version` is unset, External Secrets follows the
  SecretStash primary version and updates the Kubernetes Secret on the next
  refresh after the primary version changes.
- If `mysterybox_secret_version` is set, the sync is pinned to that exact
  SecretStash version until Terraform is updated to point at a different one.

Expected SecretStash and Kubernetes Secret structure:

- Store the source secret in SecretStash as a structured secret whose keys
  already match the contract expected by the consuming chart, operator, or
  application.
- This module uses `dataFrom.extract`, so every key/value pair from the
  SecretStash secret is copied into the target Kubernetes Secret.
- That means the target Kubernetes Secret schema is determined by the source
  SecretStash secret schema and by the expectations of the downstream consumer.

Consumer-specific guidance:

- Keep application- or chart-specific key naming requirements in the
  downstream consumer documentation, not here.
- For example, if a consumer expects keys such as `username` / `password` or
  `client_id` / `client_secret`, shape the SecretStash secret accordingly and
  document that requirement with that consumer module.

## Authentication

### Granting access to SecretStash payloads

The caller creates the Nebius IAM group, its access permits, and the reader
service account's group membership outside this module. Both authentication
methods use the permissions granted to that service account. The module syncs
the one source secret named by `mysterybox_secret_id` at any permit scope.

**For least privilege, use a dedicated service account and grant payload read
access on a single secret ID.** Choose the scope when you create the permit.

| Access needed | `--resource-id` on the access permit | Where to create the IAM group |
| --- | --- | --- |
| One secret | The source secret ID (`mbsec-…`) | The secret's project or its tenant |
| Several specific secrets | One permit for each source secret ID | Their project, or their shared tenant if the secrets are in different projects |
| Every secret in one project | The target project ID | The target project or its tenant |
| Secrets across the tenant | The tenant ID | The tenant |

Set `GROUP_PARENT_ID` to the project or tenant ID from the table. Set
`READER_SERVICE_ACCOUNT_ID` to the dedicated Nebius service account ID. Create
the group and add the reader.

```bash
GROUP_ID=$(nebius iam group create \
  --parent-id "$GROUP_PARENT_ID" \
  --name secretstash-reader \
  --format jsonpath='{.metadata.id}')

nebius iam group-membership create \
  --parent-id "$GROUP_ID" \
  --member-id "$READER_SERVICE_ACCOUNT_ID"
```

Set `RESOURCE_ID` to the secret, project, or tenant ID from the table and run
the following command. For several specific secrets, run it once per secret ID
using the same group.

```bash
nebius iam access-permit create \
  --parent-id "$GROUP_ID" \
  --resource-id "$RESOURCE_ID" \
  --role mysterybox.payload-viewer
```

The example uses the role ID from the [Nebius ESO setup guide](https://docs.nebius.com/mysterybox/kubernetes#grant-a-nebius-ai-cloud-service-account-access-to-the-secret).
The [Nebius IAM role catalog](https://docs.nebius.com/iam/authorization/roles#secretstash)
lists the payload reader role as `secretstash.payload-viewer`.

For a reader in one project and a secret in another, use a tenant-scoped group
and grant access on the exact secret ID in the other project. A tenant-wide
permit also covers that secret. The service account and secret must be in the
same tenant and region. [Nebius custom groups](https://docs.nebius.com/iam/authorization/groups/manage#setting-up-custom-groups) ·
[SecretStash regional access](https://docs.nebius.com/mysterybox/overview#secrets-and-versions)

### IAM workload identity federation on MK8s

Set `workload_identity` when the module creates the store and omit both
`service_account_credentials_secret_*` inputs. The module rejects
`workload_identity` when `create_secret_store = false`. Configure authentication
on the existing store in that case. ESO exchanges a short-lived Kubernetes
service account token for a Nebius IAM access token. This mode
requires ESO 2.10.0 or later. The example pins ESO 2.15.0 with its matching CRDs.
See the [Nebius SecretStash setup guide](https://docs.nebius.com/mysterybox/kubernetes)
for the IAM and cluster prerequisites.

`workload_identity.service_account_name` names the Kubernetes service account.
`workload_identity.iam_service_account_id` identifies the Nebius IAM service
account that can read the source secret. `service_account_namespace` is optional
and defaults to `namespace`. For a `SecretStore`, the Kubernetes service account
must be in the store's namespace. For a `ClusterSecretStore`, the module includes
the service account namespace in the reference.

Supply `workload_identity.token_request` with `controller_namespace` and
`controller_service_account_name` to have this module create the reader
ServiceAccount and its TokenRequest Role and RoleBinding. Use a dedicated reader
name for each store that manages its own account. If its namespace differs from
the target namespace, provision the reader namespace separately. With
`token_request` unset, supply the reader service account and the scoped
TokenRequest grant in the caller.

Treat the reader namespace as a trust boundary. A principal that can create
workloads there can generally choose any service account in that namespace.
Use a namespace whose workload creators are trusted with the reader's
SecretStash access, or enforce an admission policy that restricts which
workloads can use that service account. See the
[Kubernetes RBAC guidance on workload creation](https://kubernetes.io/docs/concepts/security/rbac-good-practices/#workload-creation).

The example below assumes an existing MK8s cluster and application namespace
and an IAM service account in `var.project_id`. In the root configuration,
declare `nebius/nebius`, `hashicorp/kubernetes`, `hashicorp/helm`, and
`gavinbunney/kubectl`. Configure the Kubernetes, Helm, and kubectl providers to
use the cluster identified by `var.cluster_id`. Follow the
[SecretStash access steps](#granting-access-to-secretstash-payloads) to grant
the reader access to the source secret.
The Terraform deployer needs permission to manage federated credentials in
the cluster's project. The example uses the
[Nebius federated credentials resource](https://registry.terraform.io/providers/nebius/nebius/latest/docs/resources/iam_v1_federated_credentials),
available in `nebius/nebius` 0.6.8 and later.

```hcl
locals {
  reader_service_account_name = "secretstash-reader"
  eso_service_account_name    = "external-secrets"
}

module "external_secrets_operator" {
  source = "../../modules/external-secrets-operator"

  chart_version = "2.15.0"
  values = [yamlencode({
    rbac           = { serviceAccountTokenCreate = false }
    serviceAccount = { name = local.eso_service_account_name }
  })]
}

resource "nebius_iam_v1_federated_credentials" "secretstash_reader" {
  parent_id            = var.project_id
  name                 = local.reader_service_account_name
  subject_id           = var.iam_service_account_id
  federated_subject_id = "system:serviceaccount:${var.namespace}:${local.reader_service_account_name}"

  oidc_provider = {
    issuer_url = "https://oidc.mk8s.api.nebius.cloud/${var.cluster_id}"
  }
}

module "app_secret" {
  source = "../../modules/external-secret-mysterybox"

  namespace            = var.namespace
  secret_store_name    = "nebius-mysterybox"
  target_secret_name   = "my-app-secret"
  mysterybox_secret_id = var.mysterybox_secret_id

  workload_identity = {
    service_account_name   = local.reader_service_account_name
    iam_service_account_id = nebius_iam_v1_federated_credentials.secretstash_reader.subject_id
    token_request = {
      controller_namespace            = module.external_secrets_operator.namespace
      controller_service_account_name = local.eso_service_account_name
    }
  }

  depends_on = [module.external_secrets_operator]
}
```

The example grants the ESO controller permission to request a token for
`secretstash-reader` in the namespace where that account lives. The Role allows
only `create` on `serviceaccounts/token` for that reader. For an existing ESO
release, bind the Role to its controller service account and follow the
[upgrade steps](#migrate-or-roll-back-an-existing-store) below.

On a fresh cluster, install ESO and wait for the CRDs to be established before
applying the store and ExternalSecret. Check that the `SecretStore` reports
`Valid` and that the `ExternalSecret` reports `SecretSynced` with `Ready=True`
before starting a workload that consumes the target Secret.

### Service account credentials

- With `workload_identity` unset, the module uses `serviceAccountCredsSecretRef`.
- The referenced Kubernetes Secret must hold the Nebius Subject Credentials JSON
  document under the key you pass in
  `service_account_credentials_secret_key`.
- Treat that referenced Kubernetes Secret as bootstrap infrastructure and create
  it out of band. If Terraform creates it, the credential JSON lands in
  Terraform state.

1. Create a Nebius service account for External Secrets.
2. Follow the [SecretStash access steps](#granting-access-to-secretstash-payloads)
   to grant the service account access to the source secret.
3. Generate Nebius Subject Credentials JSON for that service account.
4. Create the bootstrap Kubernetes Secret in the target namespace. If the
   namespace already exists, create the Secret before applying the module.
   If this module creates the namespace, apply first and then create the
   bootstrap Secret once the namespace exists. Reconciliation can report
   missing credentials until the Secret is present.
5. Finish any incomplete Terraform apply and check that the store and
   ExternalSecret are ready before deploying workloads that consume the synced
   Secret.

Example bootstrap Secret creation:

```bash
kubectl create secret generic nebius-mysterybox-sa-credentials \
  -n my-app \
  --from-file=subject-credentials.json=/path/to/subject-credentials.json
```

With that Secret in place, set:

```hcl
service_account_credentials_secret_name = "nebius-mysterybox-sa-credentials"
service_account_credentials_secret_key  = "subject-credentials.json"
```

### Migrate or roll back an existing store

1. Before disabling the chart's cluster-wide TokenRequest grant, give every
   other store in the release that relies on it the scoped permissions it needs.
   Upgrade the existing ESO release and its CRDs to 2.15.0. Prepare the
   IAM trust, Kubernetes service account, and TokenRequest permissions.
2. Record the ExternalSecret's refresh time and the target Secret's UID. Set
   `workload_identity` and remove the credentials Secret name and key inputs
   from the module call. Keep the same store and ExternalSecret names. Review
   the plan for an in-place store auth change before applying.
3. Keep the credentials Secret and key available while confirming that the
   live store uses only `auth.workloadIdentity` and reports `Valid`.
   Wait for a fresh `SecretSynced` reconciliation with a later refresh time
   and the original Secret UID. Once verified, remove the old bootstrap Secret
   and retire the key if no other store uses them.
4. To roll back, confirm the credentials key is still valid and its bootstrap
   Secret is present, or recreate them out of band. Remove `workload_identity`,
   restore the two credentials inputs, and apply. Keep the upgraded ESO chart
   and CRDs. Check that the store uses only `auth.serviceAccountCredsSecretRef`
   and that the ExternalSecret completes a fresh sync with the original Secret UID.
   Remove caller-managed IAM trust once no store needs that federation access.

Use the names from the examples to check reconciliation without printing the
synced payload. Substitute your namespace, store, ExternalSecret, and target
Secret names as needed.

```sh
kubectl -n my-app get secretstore nebius-mysterybox \
  -o jsonpath='{.status.conditions[?(@.type=="Ready")].reason}{"\t"}{.spec.provider.nebiusmysterybox.auth}{"\n"}'
kubectl -n my-app get externalsecret my-app-secret \
  -o jsonpath='{.status.refreshTime}{"\t"}{.status.conditions[?(@.type=="Ready")].reason}{"\n"}'
kubectl -n my-app get secret my-app-secret -o jsonpath='{.metadata.uid}{"\n"}'
```

Design notes:

- Use the default namespaced `SecretStore` for tenant isolation. A
  `ClusterSecretStore` created by this module has no namespace conditions.
  When a store must be shared across selected namespaces, manage it in the
  caller with explicit `spec.conditions` and reference it with
  `create_secret_store = false`.
- Set `create_secret_store = false` when your cluster already has a shared
  `SecretStore` or `ClusterSecretStore` and you only need a new `ExternalSecret`
  plus target Secret.
- This module intentionally outputs only secret references and IDs, never the
  secret value itself.

Best practices:

- Prefer passing `module.<name>.secret_name` into downstream modules instead of
  copying or re-exporting the underlying secret value.
- Keep the External Secrets Operator lifecycle separate from the consuming app
  modules.
- Keep the bootstrap Nebius Subject Credentials JSON out of Terraform and create
  the corresponding Kubernetes Secret with `kubectl` or another out-of-band
  secret delivery path.
- Use SecretStash version pinning through `mysterybox_secret_version` when you
  need a controlled rollout instead of following the primary version.

References:

- [External Secrets Operator security best practices](https://external-secrets.io/latest/guides/security-best-practices/)
- External Secrets Nebius MysteryBox provider:
  <https://github.com/external-secrets/external-secrets/blob/v2.15.0/docs/provider/nebius-mysterybox.md>
- External Secrets API specification:
  <https://external-secrets.io/main/api/spec/>
