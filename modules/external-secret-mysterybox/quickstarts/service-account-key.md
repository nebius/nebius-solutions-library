# Sync SecretStash to Kubernetes with a service account key

[Open the Terraform example](../examples/service-account-key/main.tf). It creates a namespaced SecretStore and an ExternalSecret. ESO reads credentials from an existing Kubernetes **bootstrap Secret**, fetches the primary version from SecretStash and writes a separate **target Secret** for your application. Only resource names, IDs and connection settings go into Terraform. For a cluster-wide store, the owning module call must set `service_account_credentials_secret_namespace` and, if using a custom CA, `ca_provider_secret_namespace`. [Cluster-wide stores](../README.md#cluster-wide-stores)

For deployment you need Terraform 1.12 or later, a working MK8s kubeconfig, an existing application namespace and a SecretStash secret with a primary version. The application namespace must contain a bootstrap Secret with valid Nebius Subject Credentials JSON. Its reader account needs `secretstash.payload-viewer` on the source secret ID.

Record the IAM key's expiry, including for credentials you already have. A target Secret can still exist after ESO loses access to SecretStash, so renew the key before that date to keep rotations reaching your application. [Renew an expiring reader key](#renew-an-expiring-reader-key)

<details>
<summary>Fresh cluster with no application namespace yet</summary>

**N1. Add the namespace to the Terraform configuration that manages your application's Kubernetes namespaces.** This is a separate root with its Kubernetes provider already pointing at the intended cluster. Use the same name you will enter in the example inputs.

```hcl
resource "kubernetes_namespace_v1" "my_app" {
  metadata {
    name = "my-app"
  }
}
```

**N2. Plan the change in that root.** Run `terraform plan -out=namespace.tfplan` and confirm it creates the intended namespace.

**N3. Apply the reviewed plan.** Run `terraform apply namespace.tfplan`. The platform configuration owns the namespace. You can now create the bootstrap Secret in it and deploy the sync example.

</details>

If you need a new reader, add the service account, group, membership and access permit from the IAM example to your IAM Terraform root. Those four resources supply the permissions for key-based authentication. The federated credential in that file is only for workload identity. [IAM Terraform resources](../examples/workload-identity/iam.tf) · [Permission scopes](workload-identity.md#grant-the-reader-access-to-secretstash)

**Already running this module?** Keep its current module block, names and Terraform state. The credentials inputs still work as written. Running this example against the same store from a second state would give both states ownership of the same Kubernetes resources.

## Deploy with Terraform

**1. Open the example from the root of your Solutions Library checkout.**

```bash
cd modules/external-secret-mysterybox/examples/service-account-key
```

**2. Create your local YAML settings file.** Keep your existing copy on later runs.

```bash
cp -n settings.yaml.example settings.yaml
```

**3. Edit `settings.yaml` for your deployment.**

Terraform reads this file directly. Set `kubeconfig_path` to the **absolute** path to the kubeconfig file, `kube_context` to the name of your MK8s context and `mysterybox_secret_id` to your `mbsec-…` ID. The remaining names can be used as written. Change them to match your namespace, bootstrap Secret or application where needed. The credentials entry name identifies the key inside the bootstrap Secret. Its contents stay outside Terraform. [Input file](../examples/service-account-key/settings.yaml.example)

Omitting `namespace` or `target_secret_name` uses the defaults `my-app` and `my-app-secret`, respectively. If you include either setting, use a valid Kubernetes name without surrounding spaces. A blank or padded value stops the Terraform plan.

- If the cluster already runs ESO, keep `install_eso` set to `false`, as specified in the sample. Its owner manages the controller, matching v1 CRDs and RBAC to read the bootstrap Secret and write the target. Use V1 and V2 below before applying to a shared release. [Check the running controller and installed API](#verify-with-kubectl)
- On a fresh cluster without ESO, its CRDs or its `external-secrets` namespace, set `install_eso` to `true`. The example installs the operator and CRDs using the installer's existing `2.2.0` default. Keep this setting on later runs. Changing it to `false` would plan removal of the release.

If the bootstrap Secret is missing, [create it before applying](#create-the-bootstrap-credentials-secret). Existing installations with valid credentials can proceed directly to Terraform.

**4. Initialize Terraform.**

```bash
terraform init
```

**5. Validate the configuration.**

```bash
terraform validate
```

**6. Create a saved plan.**

```bash
plan_dir=$(mktemp -d) && terraform plan -out="$plan_dir/sync.tfplan"
```

**7. Review the plan.**

```bash
terraform show "$plan_dir/sync.tfplan"
```

Expect a SecretStore and an ExternalSecret. A fresh ESO installation also adds the Helm release and operator namespace. For an existing operator, the plan should contain no Helm changes. Resolve unexpected replacements or deletions before applying.

**8. Apply the reviewed plan.**

```bash
terraform apply "$plan_dir/sync.tfplan"
```

## Verify with kubectl

Use Bash, kubectl and yq v4 (Mike Farah) from the Terraform example directory. On a shared release, run V1 and V2 before applying.

**V1. Point kubectl at the same cluster and namespace as Terraform.**

```bash
setting() {
  name="$1" fallback="${2-}" yq -er '
    ({(strenv(name)): strenv(fallback)} + .)[strenv(name)]
    | select(tag == "!!str") | select(test("[^[:space:]]"))' settings.yaml
}
kubeconfig=$(setting kubeconfig_path "$HOME/.kube/config")
context=$(setting kube_context)
namespace=$(setting namespace my-app)
bootstrap_name=$(setting service_account_credentials_secret_name nebius-mysterybox-sa-credentials)
bootstrap_key=$(setting service_account_credentials_secret_key subject-credentials.json)
target=$(setting target_secret_name my-app-secret)
k() { kubectl --kubeconfig "${kubeconfig:?}" --context "${context:?}" --namespace "${namespace:?}" "$@"; }
```

**V2. Check the running controller image and API field.**

```bash
eso_namespace=external-secrets  # For a shared release, enter the actual controller namespace.
kubectl --kubeconfig "${kubeconfig:?}" --context "${context:?}" -n "${eso_namespace:?}" get pods \
  -o custom-columns='POD:.metadata.name,READY:.status.containerStatuses[*].ready,IMAGE:.status.containerStatuses[*].image' &&
  k explain secretstore.spec.provider.nebiusmysterybox.auth.serviceAccountCredsSecretRef --api-version=external-secrets.io/v1
```

For a fresh install, the Ready controller reports `2.2.0`. A compatible existing credentials installation can stay on its current version. The second command must show the field description. If the image has only a digest, ask the release owner to identify its version. Resolve any mismatch or missing field before continuing.

**V3. To check the credentials reference, verify that the bootstrap Secret contains the entry Terraform will reference.**

```bash
k get secret "${bootstrap_name:?}" -o go-template='{{range $key, $_ := .data}}{{println $key}}{{end}}' |
  grep -Fx -- "${bootstrap_key:?}"
```

Expect only the entry name. If the Secret is missing, [create the bootstrap credentials Secret](#create-the-bootstrap-credentials-secret) before applying. A connection error or missing entry means the reference still needs to be corrected.

**V4. After applying, wait for ESO to sync the secret.**

```bash
k wait --for=condition=Ready --timeout=3m "externalsecret/${target:?}"
```

**V5. Check the target Kubernetes Secret.**

```bash
k get secret "${target:?}"
```

The default target is `my-app/my-app-secret`. Your application can mount it or reference its keys by name. The command shows only metadata. ESO refreshes the target from the primary SecretStash version every hour by default.

## Create the bootstrap credentials Secret

Use this one-time procedure only if the bootstrap Secret is missing. First complete V1 under [Verify with kubectl](#verify-with-kubectl) to load the namespace and bootstrap names from the Terraform input file.

<details>
<summary>Upload existing credentials or issue an expiring key</summary>

**K1. If you already have approved reader credentials, upload that file directly and continue at [Deploy with Terraform](#deploy-with-terraform).**

```bash
read -r -p 'Path to the reader’s Subject Credentials JSON: ' credentials_file
k create secret generic "${bootstrap_name:?}" \
  --from-file="${bootstrap_key:?}=$credentials_file"
```

**K2. If you need to issue a new key instead, enter the reader's IAM service account ID.**

This path uses a signed-in Nebius CLI and the Bash and yq tools from V1.

```bash
read -r -p 'Reader service account ID (serviceaccount-…): ' reader_id
```

**K3. Choose the expiry.** Press Enter for 24 hours from now, or enter a future UTC timestamp under your key-rotation policy.

```bash
default_expiry=$(yq -nr 'now | tz("UTC") | . + "24h" | format_datetime("2006-01-02T15:04:05Z")')
read -r -p "IAM key expiry, UTC (Enter for $default_expiry): " expires
expires=${expires:-$default_expiry}
```

The 24-hour expiry applies to the reader’s IAM key. After it expires, ESO can no longer obtain a new IAM token with that key. The target Kubernetes Secret keeps its last synced value and can fall behind changes in SecretStash. Renew the reader key before the deadline to keep refresh working. [Renew an expiring reader key](#renew-an-expiring-reader-key)

**K4. Issue the key and create the bootstrap Secret outside Terraform.**

The block removes the temporary private file on exit. It records the exact public key ID separately until Kubernetes confirms creation.

```bash
receipt="$HOME/.secretstash-bootstrap-${reader_id:?}.pending"
(
  set -eo pipefail
  set +x
  umask 077
  expiry="${expires:?}" yq -ne '(strenv(expiry) | to_unix) > (now | to_unix)' >/dev/null
  existing=$(k get secret "${bootstrap_name:?}" --ignore-not-found -o name)
  [[ -z "$existing" ]] || { echo 'Bootstrap Secret already exists.' >&2; exit 1; }
  [[ ! -e "$receipt" ]] || { echo "Pending key receipt: $receipt" >&2; exit 1; }
  key_dir=$(mktemp -d)
  trap 'rm -f -- "$key_dir/credentials.json"; rmdir -- "$key_dir"' EXIT
  (set -o noclobber; : > "$receipt")
  nebius iam auth-public-key generate --service-account-id "$reader_id" --expires-at "$expires" \
    --output-format service-account-json --output "$key_dir/credentials.json"
  reader="$reader_id" yq -p=json -er '.["subject-credentials"] | select(.sub == strenv(reader)) |
    .kid | select(tag == "!!str" and length > 0)' "$key_dir/credentials.json" > "$receipt"
  k create secret generic "${bootstrap_name:?}" \
    --from-file="${bootstrap_key:?}=$key_dir/credentials.json"
  rm -- "$receipt"
)
```

After Kubernetes reports `created`, continue at [Deploy with Terraform](#deploy-with-terraform). If this operation fails, resolve the issued key before retrying. [Recover an unused key](#recover-an-unused-key)

</details>

## Renew an expiring reader key

<details>
<summary>Replace the IAM key in the existing bootstrap Secret</summary>

**U1. Ask the IAM key issuer for replacement credentials for the same reader.** Record the old and new public key IDs and the new expiry. Keep the old key active while the new key is being installed. Store the replacement Subject Credentials JSON in a private file using your approved credentials process. [Nebius authorized keys](https://docs.nebius.com/iam/service-accounts/authorized-keys)

**U2. Check the replacement file against the issuer's records.** First complete V1 to select the same cluster, namespace and bootstrap entry used by Terraform. The command prints only public IDs. Confirm the reader and new key ID match before proceeding.

```bash
read -r -p 'Path to the replacement Subject Credentials JSON: ' replacement_file
yq -p=json -e '.["subject-credentials"] | select(.sub and .kid) |
  {"reader": .sub, "key_id": .kid}' "${replacement_file:?}"
```

**U3. Replace the one credentials entry in place.** The patch travels through a pipe. It preserves the other entries and metadata and fails if another writer changes the Secret during this operation.

```bash
(
  set +x
  set -eo pipefail
  revision=$(k get secret "${bootstrap_name:?}" -o jsonpath='{.metadata.resourceVersion}')
  k create secret generic "$bootstrap_name" --from-file="${bootstrap_key:?}=${replacement_file:?}" --dry-run=client -o yaml |
    revision="${revision:?}" yq '{"metadata": {"resourceVersion": strenv(revision)}, "data": .data}' |
    k patch secret "$bootstrap_name" --type=merge --patch-file=/dev/stdin
)
```

**U4. Request a fresh ESO sync.** Capture the previous refresh time first so the next check can distinguish the new sync from an older success.

```bash
previous=$(k get externalsecret "${target:?}" -o jsonpath='{.status.refreshTime}') &&
  previous=${previous:-1970-01-01T00:00:00Z} &&
  sleep 1 && k annotate externalsecret "$target" force-sync="$(date +%s)-$RANDOM" --overwrite
```

**U5. Confirm the new sync succeeded.** Repeat this read-only command until it prints a new refresh time. It checks both the timestamp and ESO's `Ready=True`, `SecretSynced` condition.

```bash
k get externalsecret "${target:?}" -o yaml | previous="${previous?Run U4 first}" yq -er '
  select(.status.refreshTime) |
  select((.status.refreshTime | to_unix) > (strenv(previous) | to_unix)) |
  select([.status.conditions[]? | select(.type == "Ready" and .status == "True" and .reason == "SecretSynced")] | length > 0) |
  .status.refreshTime'
```

A fresh sync confirms ESO can read SecretStash. `Ready` alone cannot identify the IAM key used because an earlier access token may still work. Repeat U4 and U5 after tokens issued before the replacement have expired. The IAM issuer can confirm that window.

If sync fails or the refresh time stays unchanged, keep the old key active and have the issuer investigate. If you have the previous, still-valid credentials, restore that file with U2 and U3, checking its **old** public key ID. Repeat U4 and U5 to verify recovery.

**U6. Have the issuer retire the old public key ID.** Once the post-expiry sync succeeds with the replacement installed and the issuer confirms no other consumer uses the old key, retire it. Repeat U4 and U5 after retirement. Dispose of local credential files under your approved process.

</details>

## Recover an unused key

<details>
<summary>Resolve a failed bootstrap write before retrying</summary>

**R1. Check for a successful Kubernetes write before revoking anything.**

```bash
k get secret "${bootstrap_name:?}" --ignore-not-found -o name
```

Continue only if the command succeeds with empty output. If it reports a Secret, the key may already be in use.

**R2. Verify the exact issued key and reader in IAM.**

```bash
verified_key() {
  local key_id
  key_id=$(cat "${receipt:?}") && [[ -n "$key_id" ]] || return 1
  nebius iam auth-public-key get --id "$key_id" --format yaml |
    id="$key_id" reader="${reader_id:?}" yq -e '
      select(.metadata.id == strenv(id) and .spec.account.service_account.id == strenv(reader)) |
      {"id": .metadata.id, "reader": .spec.account.service_account.id, "expires": .spec.expires_at}'
}
verified_key
```

Check the key ID, reader and expiry. If the receipt is empty or verification fails, ask the IAM owner to reconcile the issuance. Another key on the same account may serve a different workload. If the IAM owner confirms that no unused key remains and the receipt is empty, clear it with R4.

**R3. Revoke the verified unused key, then retry K4 after fixing the original error.**

```bash
(
  set -eo pipefail
  existing=$(k get secret "${bootstrap_name:?}" --ignore-not-found -o name)
  [[ -z "$existing" ]] || { echo 'Bootstrap Secret exists. Stop here.' >&2; exit 1; }
  key_id=$(verified_key | yq -er '.id')
  nebius iam auth-public-key delete --id "${key_id:?Missing verified key ID}"
  rm -- "$receipt"
)
```

**R4. If IAM confirmed that issuance left no unused key, clear the empty receipt.** This alternative to R3 only removes an empty local file. A nonempty receipt requires verification in R2.

```bash
[[ -f "${receipt:?}" && ! -s "$receipt" ]] && rm -- "$receipt"
```

</details>
