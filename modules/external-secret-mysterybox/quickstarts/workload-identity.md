# Sync a SecretStash secret on MK8s with Terraform workload identity

The [Terraform example](../examples/workload-identity/) gives ESO access to one SecretStash secret and syncs its primary version to `my-app/my-app-secret`. Terraform creates the Nebius reader, its IAM trust and access permit, and the scoped Kubernetes permissions. ESO fetches the payload with short-lived tokens. The cluster needs no bootstrap credentials Secret.

You need Terraform 1.12 or later, an existing MK8s cluster with a working kubeconfig context, existing Nebius credentials for the identity running Terraform, and a SecretStash secret in the same project and region. The required issuer check uses Bash, kubectl and Mike Farah yq v4. The deployer needs cluster administration rights and permission to read the cluster and manage the example’s IAM resources. ESO gets its own keyless runtime identity. The example pins the Nebius, Helm, Kubernetes and kubectl Terraform providers to 0.6.94, 3.3.0, 3.6.0 and 1.19.0 respectively. [Nebius provider authentication](https://docs.nebius.com/terraform-provider/authentication) · [Pinned providers](../examples/workload-identity/versions.tf)

## Configure and apply

**1. Open the example directory** from the root of this Solutions Library checkout.

```bash
cd modules/external-secret-mysterybox/examples/workload-identity
```

**2. Copy the example settings once.** Keep the same input file and Terraform state for subsequent runs.

```bash
cp -n settings.yaml.example settings.yaml
```

**3. Edit `settings.yaml`.** Set the cluster ID, absolute kubeconfig path, context name and the source SecretStash ID. For the source secret, enter its ID. Terraform reads this YAML file directly. The payload stays in SecretStash and the target Kubernetes Secret. The application namespace, Kubernetes reader, store and target Secret names in the [template](../examples/workload-identity/settings.yaml.example) can be used as written for a fresh installation. The example uses a namespaced SecretStore. A cluster-wide store that references an optional CA Secret needs an explicit namespace for that reference. [Cluster-wide stores](../README.md#cluster-wide-stores)

Choose release and namespace ownership before the first plan.

- **Fresh release:** `install_eso: true` installs ESO **2.15.0** with matching CRDs. This state owns the release and its `external-secrets` namespace. The chart’s cluster-wide TokenRequest grant is disabled. The module grants the controller permission to request tokens for `my-app/secretstash-reader`.
- **Existing release:** Set `install_eso: false` *before the first plan* and have the release owner confirm the controller runs ESO 2.10.0 or later and the installed SecretStore CRD supports `auth.workloadIdentity`. Set `eso_namespace` and `eso_service_account_name` in the same settings file if the controller uses different names. Existing cluster-wide grants also apply to the controller. Scope the other token-based stores before the owner disables that broad grant. Changing this setting from `true` to `false` after creation plans removal of the owned release and namespace. [Nebius ESO requirements](https://docs.nebius.com/secretstash/kubernetes#install-eso)

- **Application namespace:** Set `namespace` to the application’s namespace. Set `create_namespace: true` to create it, or `false` to use one managed elsewhere. Changing ownership after creation can plan deletion of the namespace and its contents. The selected namespace and reader name also set the exact IAM trust subject.

**4. Verify that the kubeconfig context points to the cluster IAM will trust.** Run this read-only check in Bash and keep the same shell for the remaining steps. It reads the path, context and cluster ID from `settings.yaml` and checks the issuer advertised by that Kubernetes API.

```bash
verify_cluster() (
  set -o pipefail
  kubeconfig=$(yq -er '(.kubeconfig_path // (strenv(HOME) + "/.kube/config")) | select(tag == "!!str" and test("^/"))' settings.yaml) &&
    context=$(yq -er '.kube_context | select(tag == "!!str" and test("[^[:space:]]"))' settings.yaml) &&
    cluster=$(yq -er '.cluster_id | select(tag == "!!str" and test("[^[:space:]]"))' settings.yaml) ||
    { echo 'Check the absolute kubeconfig path, context and cluster ID in settings.yaml.' >&2; exit 1; }

  issuer=$(kubectl --kubeconfig "$kubeconfig" --context "$context" get --raw /.well-known/openid-configuration |
    yq -p=json -er '.issuer | select(tag == "!!str" and length > 0)') ||
    { echo "Could not read a valid issuer from context $context." >&2; exit 1; }

  expected="https://oidc.mk8s.api.nebius.cloud/$cluster"
  if [[ "$issuer" != "$expected" ]]; then
    printf 'Cluster mismatch. Expected %s, received %s.\n' "$expected" "$issuer" >&2
    exit 1
  fi
  printf 'Verified cluster issuer: %s\n' "$issuer"
)
verify_cluster
```

Continue after `Verified cluster issuer` names your cluster. On failure, correct the saved settings or cluster connection and repeat this check.

**5. Initialize Terraform.**

```bash
terraform init
```

**6. Validate the configuration.**

```bash
terraform validate
```

**7. Create a fresh plan.** Use the same shell for the next three actions. Each action depends on the previous one succeeding.

```bash
plan_dir=$(mktemp -d) && verify_cluster && terraform plan -out="$plan_dir/sync.tfplan"
```

**8. Review that plan.**

```bash
terraform show "$plan_dir/sync.tfplan"
```

Expect a reader account and group, one membership, a permit on the source secret, exact issuer/subject trust, scoped Kubernetes RBAC, the SecretStore and the ExternalSecret. A fresh release adds ESO and its namespace. Reusing a release should produce no Helm changes. An unexpected replacement or deletion needs investigation before apply.

**9. Apply only after the plan review succeeds.** If your settings or kubeconfig context change, restart at step 4 and create a fresh plan.

```bash
terraform apply "$plan_dir/sync.tfplan"
```

With the default values, the trust subject is `system:serviceaccount:my-app:secretstash-reader`. Only that reader is named in the module’s TokenRequest Role. The sync module waits for the managed ESO release and IAM grants during apply. [Terraform resources](../examples/workload-identity/main.tf) · [IAM and trust](../examples/workload-identity/iam.tf)

## Verify the sync

These optional checks use Bash, kubectl and Mike Farah yq v4. They read only metadata and authentication references. The source payload stays private.

**V1. Point kubectl at the same cluster and namespace as the example.**

```bash
kubeconfig=$(yq -er '.kubeconfig_path // (strenv(HOME) + "/.kube/config")' settings.yaml)
context=$(yq -er '.kube_context | select(tag == "!!str" and length > 0)' settings.yaml)
namespace=$(yq -er '.namespace // "my-app"' settings.yaml)
store=$(yq -er '.secret_store_name // "nebius-mysterybox"' settings.yaml)
target=$(yq -er '.target_secret_name // "my-app-secret"' settings.yaml)
reader=$(yq -er '.reader_service_account_name // "secretstash-reader"' settings.yaml)
k() { kubectl --kubeconfig "${kubeconfig:?}" --context "${context:?}" -n "${namespace:?}" "$@"; }
```

**V2. Verify the store uses workload identity.** Expected output contains only the `workloadIdentity` auth field, the configured Kubernetes reader and its IAM ID.

```bash
k get secretstore "${store:?}" -o yaml | READER="${reader:?}" yq -e '
  .spec.provider.nebiusmysterybox.auth |
  select((length == 1) and has("workloadIdentity") and .workloadIdentity.serviceAccountRef.name == strenv(READER))'
```

**V3. Wait for ESO to finish the first sync.**

```bash
k wait --for=condition=Ready --timeout=3m "externalsecret/${target:?}"
```

**V4. Check the target Secret.**

```bash
k get secret "${target:?}"
```

With the default inputs, a workload in `my-app` can reference `my-app-secret`. After a different version of the source becomes primary, ESO refreshes the target on its interval (default `1h`). Mounted Secret volumes update asynchronously. Environment variables and `subPath` mounts need a Pod restart.

## Grant the reader access to SecretStash

The **caller creates the IAM permit** in [iam.tf](../examples/workload-identity/iam.tf). **One secret ID is recommended.** With the example YAML unchanged, Terraform grants `secretstash.payload-viewer` on `mysterybox_secret_id` only. ESO always syncs that one configured source.

Anyone who can act as this reader gets its full IAM access. For example, someone allowed to run a Pod as the trusted Kubernetes service account can use the reader’s permissions. A project-wide grant lets them read other secrets in that project even when this ExternalSecret syncs a single secret.

For a broader grant, add one of the following alternatives to `settings.yaml` before planning. Each entry in `iam_permit_targets` becomes one Terraform-managed IAM permit. These entries replace the default grant, so the chosen scope must still cover the source.

**Several named secrets.** List their exact IDs, including the configured source.

```yaml
iam_permit_targets:
  - mbsec-source-id
  - mbsec-second-id
```

**All secrets in a project.** Use the project ID as the single target. This includes future secrets created in that project.

```yaml
iam_permit_targets:
  - project-target-id
```

**All secrets in the tenant.** Use a tenant-owned group and grant the tenant ID. This includes future secrets across its projects, subject to regional access rules.

```yaml
iam_group_parent_id: tenant-your-id
iam_permit_targets:
  - tenant-your-id
```

For a source or target project elsewhere in the same tenant, add `iam_group_parent_id: tenant-your-id` and grant its **exact secret ID** or target project ID. The reader and source must be in the same region. A tenant-owned group can hold a single-secret permit without granting tenant-wide access. The reader and federated credential stay in the cluster’s project. [IAM group ownership](https://docs.nebius.com/iam/authorization/groups/manage#setting-up-custom-groups) · [SecretStash regional access](https://docs.nebius.com/secretstash/overview#secrets-and-versions)
