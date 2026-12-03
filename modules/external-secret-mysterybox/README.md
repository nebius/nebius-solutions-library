#####################################################################
# NOTE: This is a module and should not be run manually or standalone
#####################################################################

Creates an External Secrets `SecretStore` or `ClusterSecretStore` and an
`ExternalSecret` that syncs one Nebius SecretStash secret into a Kubernetes
Secret. The provider and module inputs retain the `mysterybox` identifier.

Use this module when Terraform-managed workloads need a Kubernetes Secret
reference but should not read the underlying secret value into Terraform
variables or state.

What this module manages:

- An optional namespace for the ExternalSecret target Secret
- An optional `SecretStore` or `ClusterSecretStore` for the Nebius MysteryBox
  provider
- One `ExternalSecret` that extracts all key/value pairs from one MysteryBox
  secret into one Kubernetes Secret
- An optional Kubernetes reader service account and scoped TokenRequest RBAC

What this module does not manage:

- Nebius service account creation
- Nebius MysteryBox secret creation
- External Secrets Operator installation
- Nebius IAM federated credentials and SecretStash access grants
- Any consumer-specific wiring beyond exposing the resulting Secret name
- The bootstrap Kubernetes Secret that holds the Nebius Subject Credentials JSON
  used by credentials-based authentication

Creation boundary:

- Provided by the caller:
  - The Nebius MysteryBox secret identified by `mysterybox_secret_id`
  - The Nebius service account used by External Secrets
  - The permissions that allow that service account to read MysteryBox payloads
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

The `ExternalSecret` tells External Secrets Operator (ESO) which SecretStash
payload to fetch and which Kubernetes Secret to reconcile. The `SecretStore`
identifies the dedicated Kubernetes reader service account and the Nebius IAM
service account that ESO should use.

```mermaid
sequenceDiagram
    box Managed Kubernetes (MK8s)
        participant K8s as Kubernetes API
        participant ESO as External Secrets Operator
        participant Kubelet
        participant Pod as Application Pod
    end
    box Nebius AI Cloud APIs
        participant IAM as Nebius IAM
        participant Stash as SecretStash
    end
    ESO->>K8s: TokenRequest for the reader service account
    K8s-->>ESO: Return a short-lived reader JWT
    ESO->>IAM: Exchange JWT for an IAM access token
    Note over IAM: Trust checks the OIDC issuer<br/>and reader identity
    IAM-->>ESO: Return a short-lived IAM access token
    ESO->>Stash: Read the authorized secret payload
    Stash-->>ESO: Return the secret payload
    ESO->>K8s: Create or update the target Kubernetes Secret
    Kubelet->>K8s: Read the Secret referenced by the Pod
    K8s-->>Kubelet: Return the target Secret
    Kubelet-->>Pod: Mount the Secret or set<br/>startup environment variables
```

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

1. Keep the real secret value in Nebius MysteryBox.
2. Use External Secrets to sync that value into Kubernetes.
3. Pass only the resulting Kubernetes Secret name to downstream modules that
   consume Kubernetes Secrets.

This is better than reading the secret value into Terraform variables because it
keeps the secret material out of Terraform plan output, provider configuration,
and most state paths.

Only roots that actually choose this MysteryBox + External Secrets composition
need a `mysterybox_secret_id` variable. Consumers that use inline credentials
or an already-existing Kubernetes Secret do not need this module at all.

Version behavior:

- If `mysterybox_secret_version` is unset, External Secrets follows the
  MysteryBox primary version and updates the Kubernetes Secret on the next
  refresh after the primary version changes.
- If `mysterybox_secret_version` is set, the sync is pinned to that exact
  MysteryBox version until Terraform is updated to point at a different one.

Expected MysteryBox and Kubernetes Secret structure:

- Store the source secret in MysteryBox as a structured secret whose keys
  already match the contract expected by the consuming chart, operator, or
  application.
- This module uses `dataFrom.extract`, so every key/value pair from the
  MysteryBox secret is copied into the target Kubernetes Secret.
- That means the target Kubernetes Secret schema is determined by the source
  MysteryBox secret schema and by the expectations of the downstream consumer.

Consumer-specific guidance:

- Keep application- or chart-specific key naming requirements in the
  downstream consumer documentation, not here.
- For example, if a consumer expects keys such as `username` / `password` or
  `client_id` / `client_secret`, shape the MysteryBox secret accordingly and
  document that requirement with that consumer module.

## Authentication

### IAM workload identity federation on MK8s

Set `workload_identity` when the module creates the store and omit both
`service_account_credentials_secret_*` inputs. ESO exchanges a short-lived
Kubernetes service account token for a Nebius IAM access token. This mode
requires ESO 2.10.0 or later and the matching CRDs. Nebius IAM Federated
Credentials are in Public Preview for MK8s issuers. See the
[Nebius SecretStash setup guide](https://docs.nebius.com/mysterybox/kubernetes).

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
`token_request` unset, supply the account and permissions in the caller as shown
below.

The example below assumes an existing MK8s cluster and application namespace
and an IAM service account in `var.project_id`. In the root configuration,
declare `nebius/nebius`, `hashicorp/kubernetes`, `hashicorp/helm`, and
`gavinbunney/kubectl`. Configure the Kubernetes, Helm, and kubectl providers to
use the cluster identified by `var.cluster_id`. Grant `mysterybox.payload-viewer`
on the source SecretStash secret to a Nebius IAM group and add the IAM service
account to the group. The example uses the
[Nebius federated credentials resource](https://registry.terraform.io/providers/nebius/nebius/latest/docs/resources/iam_v1_federated_credentials),
available in `nebius/nebius` 0.6.8 and later.

```hcl
module "external_secrets_operator" {
  source = "../../modules/external-secrets-operator"

  chart_version = "2.10.0"
  values = [yamlencode({
    rbac           = { serviceAccountTokenCreate = false }
    serviceAccount = { name = "external-secrets" }
  })]
}

resource "kubernetes_service_account_v1" "secretstash_reader" {
  metadata {
    name      = "secretstash-reader"
    namespace = var.namespace
  }
}

resource "kubernetes_role_v1" "secretstash_token_request" {
  metadata {
    name      = "secretstash-token-request"
    namespace = var.namespace
  }

  rule {
    api_groups     = [""]
    resources      = ["serviceaccounts/token"]
    resource_names = [kubernetes_service_account_v1.secretstash_reader.metadata[0].name]
    verbs          = ["create"]
  }
}

resource "kubernetes_role_binding_v1" "secretstash_token_request" {
  metadata {
    name      = "secretstash-token-request"
    namespace = var.namespace
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "Role"
    name      = kubernetes_role_v1.secretstash_token_request.metadata[0].name
  }

  subject {
    kind      = "ServiceAccount"
    name      = "external-secrets"
    namespace = module.external_secrets_operator.namespace
  }
}

resource "nebius_iam_v1_federated_credentials" "secretstash_reader" {
  parent_id            = var.project_id
  name                 = "secretstash-reader"
  subject_id           = var.iam_service_account_id
  federated_subject_id = "system:serviceaccount:${var.namespace}:${kubernetes_service_account_v1.secretstash_reader.metadata[0].name}"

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
    service_account_name   = kubernetes_service_account_v1.secretstash_reader.metadata[0].name
    iam_service_account_id = var.iam_service_account_id
  }

  depends_on = [
    module.external_secrets_operator,
    kubernetes_role_binding_v1.secretstash_token_request,
    nebius_iam_v1_federated_credentials.secretstash_reader,
  ]
}
```

The example grants the ESO controller permission to request a token for
`secretstash-reader` in the namespace where that account lives. For an existing
ESO release, bind the role to its actual controller service account. Before
disabling the chart's cluster-wide TokenRequest grant on an existing release,
ensure any other token-based stores have the permissions they need.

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

Bootstrap sequence:

Out of band before Terraform:

1. Create a Nebius service account for External Secrets.
2. Grant that service account permission to read MysteryBox payloads for the
   secrets you want to sync.
3. Generate Nebius Subject Credentials JSON for that service account.
4. Create the bootstrap Kubernetes Secret that External Secrets will use for
   authentication.

Created by Terraform after those steps:

5. Run Terraform for `external-secret-mysterybox` and any downstream consumer
   modules.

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

Process timing:

- The bootstrap Secret must exist before External Secrets can successfully
  reconcile the `SecretStore` and `ExternalSecret`.
- In practice, that means the target namespace must exist first, then the
  bootstrap Secret must be created, and only then can the secret-sync modules
  complete successfully.
- If this module is also creating the target namespace, apply once to create
  the namespace, create the bootstrap Secret out of band, and then apply again
  so the `SecretStore` and `ExternalSecret` can reconcile successfully.

### Migrate or roll back an existing store

1. Upgrade the existing ESO release and its CRDs to 2.10.0 or later. Prepare the
   IAM trust, Kubernetes service account, and TokenRequest permissions.
2. Set `workload_identity` and remove the credentials Secret name and key inputs
   from the module call. Keep the same store and ExternalSecret names. Review
   the plan for an in-place store auth change before applying.
3. Keep the credentials Secret and key available while confirming the live
   store uses only `auth.workloadIdentity`, reports `Valid`, and completes a
   fresh sync. Once the migration is verified, remove the old bootstrap Secret
   and retire the key if no other store uses them.
4. To roll back, confirm the credentials key is still valid and its bootstrap
   Secret is present, or recreate them out of band. Remove `workload_identity`,
   restore the two credentials inputs, apply, and check a fresh sync.

Design notes:

- `secret_store_kind` defaults to `SecretStore` because namespace-scoped stores
  are usually easier to reason about and safer for tenant isolation.
- Set `create_secret_store = false` when your cluster already has a shared
  `SecretStore` or `ClusterSecretStore` and you only need a new `ExternalSecret`
  plus target Secret. Configure authentication on the existing store.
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
- Use MysteryBox version pinning through `mysterybox_secret_version` when you
  need a controlled rollout instead of following the primary version.

References:

- External Secrets Nebius MysteryBox provider:
  <https://external-secrets.io/v2.10.0/provider/nebius-mysterybox/>
- External Secrets API specification:
  <https://external-secrets.io/main/api/spec/>
