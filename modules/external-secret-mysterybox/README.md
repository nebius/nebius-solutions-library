# Use SecretStash secrets in Kubernetes

Use this Terraform module to make a secret stored in Nebius SecretStash available
to an application on Kubernetes. Give Terraform the SecretStash ID and the name
your application expects. External Secrets Operator (ESO) reads the value and
creates the Kubernetes Secret. When you rotate the source, ESO refreshes it on
the configured interval (one hour by default). No Terraform apply is needed for
rotation, and the payload stays out of state.

## First installation

Start with an existing MK8s cluster and a secret in SecretStash. In the example
for your authentication method, copy `settings.yaml.example` to `settings.yaml`
and enter your cluster details and SecretStash ID. Terraform reads this YAML
directly. Both examples produce the same application Secret, `my-app-secret`.

<a id="iam-workload-identity-federation-on-mk8s"></a>
<a id="service-account-credentials"></a>
<a id="1-prepare-the-cluster-and-source-secret"></a>
<a id="2a-iam-workload-identity-federation-on-mk8s"></a>
<a id="2b-service-account-credentials"></a>
<a id="3-apply-and-verify-the-sync"></a>
<a id="4-consume-the-secret-and-verify-rotation"></a>

| Authentication | What you configure | Terraform example |
| --- | --- | --- |
| Workload identity federation (recommended on MK8s) | Terraform grants the reader access to one secret and tells Nebius IAM which Kubernetes ServiceAccount to trust. ESO exchanges a short-lived token. This path needs no bootstrap key. | [Numbered instructions](quickstarts/workload-identity.md) · [Terraform files](examples/workload-identity/) |
| Service account key (original method) | Start with the application namespace. If it lacks the bootstrap credentials Secret, create that Secret once outside Terraform. Then apply the example with its name and data key. Existing users can keep their current credentials. | [Numbered instructions](quickstarts/service-account-key.md) · [Terraform files](examples/service-account-key/) |

To change how an **existing** store authenticates while keeping the same target
Secret, follow the [migration and rollback walkthrough](quickstarts/migration-and-rollback.md).

### What Terraform manages

- **The caller** is your Terraform configuration. The federation example creates a dedicated Nebius reader, a group, a single-secret permit and an IAM trust. To use IAM resources another team already manages, adapt your caller to reference their IDs. [IAM resources in the example](examples/workload-identity/iam.tf)
- **The operator module** installs ESO and its CRDs through the Helm provider when the caller owns the installation. SecretStash federation requires ESO `2.10.0` or later and matching CRDs. The federation example uses `2.15.0`. The credentials installer defaults to `2.2.0`. [ESO installer settings](../external-secrets-operator/README.md#secretstash-authentication)
- **This module** creates the `SecretStore` (how ESO authenticates) and the `ExternalSecret` (what ESO syncs and where). In the federation example it also creates the Kubernetes reader and grants ESO permission to request tokens for that reader.

If the cluster already runs ESO, set `install_eso: false` in the example YAML
before the first apply. The existing release owner manages its version, CRDs
and controller permissions. Use `true` only to install a new release.

## Architecture

![ESO obtains a short-lived token for the Kubernetes reader, exchanges it with Nebius IAM and refreshes the workload's Secret from SecretStash.](../../.assets/secretstash-workload-identity.svg)

1. ESO asks Kubernetes for a short-lived token for the reader ServiceAccount. In this example, it lives in the application's namespace.
2. Nebius IAM checks which cluster issued the token and which ServiceAccount it identifies. It issues an access token for the Nebius service account trusted to read the source secret.
3. ESO reads the primary version from SecretStash and writes its keys into the target Kubernetes Secret. The application consumes that Secret through Kubernetes.

With the original key method, ESO authenticates to Nebius IAM using the private
key in a bootstrap Kubernetes Secret. The application consumes the same target
Secret with either method.

Restrict who can read Secrets and create pods in the namespace, and configure
encryption at rest. A user who can create pods there may be able to select the
reader ServiceAccount or mount the target Secret. [Kubernetes RBAC guidance](https://kubernetes.io/docs/concepts/security/rbac-good-practices/#workload-creation)

## Granting access to SecretStash payloads

You choose which SecretStash secrets a workload identity can read. The caller
grants that access in Nebius IAM. **One secret per workload is the recommended
starting point.**

| Scope | What the workload can read |
| --- | --- |
| One secret | One secret, including its keys and versions. This includes new versions after rotation. |
| Selected secrets | The specific secrets the workload needs, such as its database password and API token. Each secret gets its own grant. |
| Project | All current and future secrets in one project. |
| Tenant | All current and future secrets across the tenant's projects. |

A secret is the smallest permission boundary. If two values need different
readers, store them in separate secrets. At every scope, the reader and the
secret must be in the same region. [IAM scopes](https://docs.nebius.com/iam/authorization/groups#custom-groups) · [SecretStash regional access](https://docs.nebius.com/secretstash/overview#secrets-and-versions)

[Configure the reader's permissions in the workload identity walkthrough](quickstarts/workload-identity.md#grant-the-reader-access-to-secretstash).

## Migrate or roll back an existing store

**Upgrading this module?** Existing namespaced `SecretStore` callers can keep
their current inputs. If this module owns a `ClusterSecretStore`, add the
following inputs to the owning module call before planning the upgrade. The
plan fails if a required namespace is missing.

- If ESO uses a **service account key**, set `service_account_credentials_secret_namespace` to the namespace containing the existing bootstrap credentials Secret.
- If ESO uses a **custom CA** with either auth method, set `ca_provider_secret_namespace` to the namespace containing the existing CA Secret. The two Secrets can be in different namespaces.

To switch an existing credentials-backed store to federation in place, follow
the [migration and rollback walkthrough](quickstarts/migration-and-rollback.md).

## Module reference

The Terraform path `modules/external-secret-mysterybox`, `mysterybox_*` inputs
and ESO provider key `nebiusmysterybox` retain their existing names. The caller
manages the cloud secret, IAM resources and operator. The module creates the
ExternalSecret and optionally the namespace, store and reader/RBAC. ESO owns
the resulting Kubernetes Secret. Pass `module.app_secret.secret_name` to the
consumer. [All inputs](variables.tf) · [All outputs](outputs.tf) · [Operator installation module](../external-secrets-operator/README.md)

- Set `create_namespace = true` if the module owns a new target namespace.
  When bootstrap credentials are required, creating the namespace before the
  bootstrap Secret avoids a missing-credentials reconciliation.
- `workload_identity.service_account_namespace` defaults to the target
  namespace and must match it for a namespaced store. For a cluster store,
  provision any separate reader namespace first. Give each managed reader a
  dedicated name. Omit `token_request` only if the caller supplies the Kubernetes
  reader ServiceAccount and scoped TokenRequest permission.
- Supply valid Kubernetes names without surrounding spaces for `namespace` and
  `target_secret_name`. Omitting these settings in the examples selects `my-app`
  and `my-app-secret`. An explicit blank fails validation.
- ESO uses `dataFrom.extract`. Shape SecretStash keys around the consumer's
  contract and select a `refresh_interval` that suits the workload.
  [ESO Nebius provider](https://github.com/external-secrets/external-secrets/blob/v2.15.0/docs/provider/nebius-mysterybox.md) · [ESO security guidance](https://external-secrets.io/latest/guides/security-best-practices/)

### Cluster-wide stores

Use a namespaced `SecretStore` for one application. Use a `ClusterSecretStore` when several application namespaces should share the **same Nebius reader and its IAM permissions**. The following settings go in the Terraform **module call that owns the store**. The quickstart YAML files configure namespaced stores.

1. **Name the store and its consumers.** Here the module creates an ExternalSecret in `payments`. ESO also accepts references to this store from `invoicing`. Include the module's own application namespace. An empty set fails validation. Omitting the setting or passing `null` leaves the store available to all namespaces.

   ```hcl
   namespace                        = "payments"
   secret_store_kind                = "ClusterSecretStore"
   secret_store_name                = "shared-secretstash"
   cluster_store_allowed_namespaces = ["payments", "invoicing"]
   ```

2. **Choose one authentication method.** With credentials, put the bootstrap Secret in an existing namespace, give the ESO controller read access there and pass only its reference. Keep the credentials JSON outside Terraform.

   ```hcl
   service_account_credentials_secret_namespace = "eso-auth"
   service_account_credentials_secret_name      = "secretstash-credentials"
   service_account_credentials_secret_key       = "subject-credentials.json"
   ```

   With federation, set `workload_identity` instead. Provision the reader namespace first and bind the IAM trust to the MK8s issuer and `system:serviceaccount:eso-auth:secretstash-reader`. The example below grants the actual controller permission to request tokens for that one reader in `eso-auth`. The controller namespace and ServiceAccount name must match your release.

   ```hcl
   workload_identity = {
     service_account_namespace = "eso-auth"
     service_account_name      = "secretstash-reader"
     iam_service_account_id    = var.iam_reader_id
     token_request = {
       controller_namespace            = "external-secrets"
       controller_service_account_name = "external-secrets"
     }
   }
   ```

3. **If either method needs a custom CA, identify its Secret.** Set `ca_provider_secret_namespace` to its existing namespace and `ca_provider_secret_name` to its name. `ca_provider_secret_key` defaults to `ca.crt`. Give the controller read access to that Secret and restrict who can change it. Supply a nonempty PEM bundle that trusts the IAM and SecretStash endpoints. With the public endpoints and standard trust roots, omit the CA settings.
4. **Connect additional applications.** In each consumer's module call, set `create_secret_store = false`, `secret_store_kind = "ClusterSecretStore"` and `secret_store_name = "shared-secretstash"`. Legacy credentials and CA name/key arguments in a consumer call have no effect on the shared store. Configure them and the allowed namespaces on its owner. Omit authentication and CA reference namespaces on the consumer. For label selectors or namespace regular expressions, manage the store’s `spec.conditions` in your own manifest and reference it the same way. Keep ownership of deployed stores in place. Turning off creation on an existing owner plans deletion of the shared store. [ESO store conditions](https://external-secrets.io/latest/api/clustersecretstore/#example)

The release owner enables cluster-store reconciliation, watches the application namespaces and grants the controller access to write their target Secrets. Namespace conditions limit which ExternalSecrets may use this store. Each allowed consumer can request any source its IAM reader may read.

For a new shared store, use ESO `2.15.0` with matching CRDs, or a supported release that includes its security fixes. The `2.2.0` installer default is retained for existing credentials deployments. Monitor the **ExternalSecret** condition and its last successful refresh: the store can report `Valid` while a TLS error prevents the next payload read. [Installer settings](../external-secrets-operator/README.md#secretstash-authentication) · [ESO cluster-store security advisory](https://github.com/external-secrets/external-secrets/security/advisories/GHSA-ghx2-3pvr-6px5)
