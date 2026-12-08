#####################################################################
# NOTE: This is a module and should not be run manually or standalone
#####################################################################

Installs the External Secrets Operator into a Kubernetes cluster with Helm.

Use this module when workloads in the cluster need to consume Kubernetes
Secrets that are synced from an external system such as Nebius MysteryBox.

What this module manages:

- An optional namespace for the External Secrets Operator
- A Helm release for the External Secrets Operator
- External Secrets CRD installation when enabled

What this module does not manage:

- Any `SecretStore`, `ClusterSecretStore`, or `ExternalSecret` resources
- Nebius service account creation
- Nebius MysteryBox secret creation
- Consumer-specific secret wiring

The calling configuration supplies the secret backend and its authentication
prerequisites. For SecretStash, use the
[secret sync module](../external-secret-mysterybox/README.md) to configure the
store and synced Secret.

Inputs:

- `namespace`
- `create_namespace`
- `release_name`
- `repository_url`
- `chart_name`
- `chart_version`
- `install_crds`
- `atomic`
- `wait`
- `timeout_seconds`
- `values`

Outputs:

- `namespace`
- `helm_release_name`
- `chart_version`

Example usage:

```hcl
module "external_secrets_operator" {
  source = "../../modules/external-secrets-operator"

  providers = {
    kubernetes = kubernetes
    helm       = helm
  }
}

module "app_secret" {
  source = "../../modules/external-secret-mysterybox"

  namespace                               = "my-app"
  create_namespace                        = true
  secret_store_name                       = "nebius-mysterybox"
  service_account_credentials_secret_name = "nebius-mysterybox-sa-credentials"
  service_account_credentials_secret_key  = "subject-credentials.json"
  target_secret_name                      = "my-app-secret"
  mysterybox_secret_id                    = var.mysterybox_secret_id

  depends_on = [module.external_secrets_operator]

  providers = {
    kubernetes = kubernetes
    kubectl    = kubectl
  }
}
```

- If the target namespace already exists, you can leave
  `create_namespace = false` in the downstream secret-sync module.


Recommended layering:

1. Install `external-secrets-operator`
2. Sync provider-backed secrets with `external-secret-mysterybox`
3. Pass only the resulting Kubernetes Secret name into consumer modules

Only the roots that opt into this provider-backed secret flow need to carry a
MysteryBox secret ID variable. This module itself stays generic and does not
assume any specific consumer.

## SecretStash authentication

- For workload identity federation, set `chart_version` to `"2.15.0"` or a
  later supported release. Keep `install_crds = true` unless you already manage
  compatible CRDs separately. The
  [MK8s workload identity example](../external-secret-mysterybox/README.md#iam-workload-identity-federation-on-mk8s)
  configures IAM trust and grants TokenRequest permissions for a specific service
  account.
- The default chart version is still `2.2.0`. Credentials-based deployments
  can keep using their existing bootstrap Secret. Create that Secret out of band
  so the Nebius service account credentials stay out of Terraform state. See the
  [credentials-based setup](../external-secret-mysterybox/README.md#service-account-credentials).

References:

- External Secrets Operator getting started:
  <https://external-secrets.io/latest/introduction/getting-started/>
- External Secrets Nebius MysteryBox provider:
  <https://github.com/external-secrets/external-secrets/blob/v2.15.0/docs/provider/nebius-mysterybox.md>
