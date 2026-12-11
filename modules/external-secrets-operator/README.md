#####################################################################
# NOTE: This is a module and should not be run manually or standalone
#####################################################################

Installs External Secrets Operator (ESO) through Terraform's Helm provider. Run
`terraform apply` from the configuration that owns the release. Applications
on a cluster with an existing ESO installation can reuse that release.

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

For federation, add these settings to your operator module call. ESO introduced
SecretStash workload identity in `2.10.0`. The walkthrough uses `2.15.0` with
its matching CRDs and turns off the controller's cluster-wide TokenRequest grant.
If the release serves other token-based stores, grant their scoped permissions
**before** changing the shared release. Preserve any other Helm values your release uses.

```hcl
chart_version = "2.15.0"
install_crds  = true
values = [yamlencode({
  rbac = { serviceAccountTokenCreate = false }
})]
```

In the secret sync module, set `workload_identity.token_request` to the actual
controller namespace and ServiceAccount so ESO can request a token for the
named reader. If another tool manages the CRDs, update them through that tool.
[MK8s workload identity quickstart](../external-secret-mysterybox/quickstarts/workload-identity.md)

The default chart version is still `2.2.0`. Credentials-based deployments can
keep their existing release and bootstrap Secret. Create the Secret outside
Terraform to keep the private key out of state.
[Credentials quickstart](../external-secret-mysterybox/quickstarts/service-account-key.md)

References:

- External Secrets Operator getting started:
  <https://external-secrets.io/latest/introduction/getting-started/>
- External Secrets Nebius MysteryBox provider:
  <https://github.com/external-secrets/external-secrets/blob/v2.15.0/docs/provider/nebius-mysterybox.md>
