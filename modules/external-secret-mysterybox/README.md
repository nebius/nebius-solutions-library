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

If the cluster already runs ESO, select `install_eso = false` in the example
before the first apply. The existing release owner manages its version, CRDs
and controller permissions. Use `true` only to install a new release.

## Architecture

![ESO obtains a short-lived token for the Kubernetes reader, exchanges it with Nebius IAM and refreshes the workload's Secret from SecretStash.](../../.assets/secretstash-workload-identity.svg)

1. ESO asks Kubernetes for a short-lived token for the reader ServiceAccount in the workload's namespace.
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

An existing credentials-backed store can switch to federation in place. The
[migration and rollback walkthrough](quickstarts/migration-and-rollback.md)
shows how to change authentication, verify a fresh sync and confirm the
application still uses the same Kubernetes Secret.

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
- ESO uses `dataFrom.extract`. Shape SecretStash keys around the consumer's
  contract and select a `refresh_interval` that suits the workload.
  [ESO Nebius provider](https://github.com/external-secrets/external-secrets/blob/v2.15.0/docs/provider/nebius-mysterybox.md) · [ESO security guidance](https://external-secrets.io/latest/guides/security-best-practices/)

### Cluster-wide stores

Both walkthroughs use a namespaced `SecretStore`. Choose a `ClusterSecretStore` only when several namespaces need the same store. With ESO 2.15.0, a cluster-wide store must name the namespace of each Kubernetes Secret it reads for bootstrap credentials or a custom CA certificate. This module has no inputs for those two reference namespaces. [ESO Secret selector validation](https://github.com/external-secrets/external-secrets/blob/v2.15.0/runtime/esutils/utils.go#L449-L456)

1. **Configure the shared store in its owning Terraform configuration.** Under `spec.provider.nebiusmysterybox`, set `auth.serviceAccountCredsSecretRef.namespace` when using credentials and `caProvider.certSecretRef.namespace` when using a custom CA. Each value is the namespace containing that Secret. For federation, configure the reader and its TokenRequest permissions there. A module-managed federated store can name its reader namespace through `workload_identity.service_account_namespace`.
2. **Limit which application namespaces can use it.** Set `spec.conditions` on the caller-managed store. A module-managed cluster-wide store is available to all namespaces. [ESO cluster-wide store conditions](https://external-secrets.io/latest/api/clustersecretstore/#example)
3. **Reference the existing store from a consumer module call.** Set `create_secret_store = false`, `secret_store_kind = "ClusterSecretStore"`, and `secret_store_name` to the shared store's name. The configuration from step 1 keeps ownership. If a module call already owns the store, leave its `create_secret_store` setting in place. Turning it off there plans a deletion that affects every consumer. Before applying the consumer plan, confirm it shows zero creates, replacements or deletions for the store itself.
