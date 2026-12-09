# SecretStash External Secrets module

Give a Kubernetes workload access to secrets stored in Nebius AI Cloud SecretStash.
External Secrets Operator (ESO) reads a SecretStash secret and keeps a named
Kubernetes Secret up to date. Terraform handles resource names and IDs. The
payload stays out of Terraform variables, plans and state.

## First installation

| Choose a quickstart | Steps |
| --- | --- |
| **Workload identity on MK8s** — first sync without a service account key | [1. Prepare](#1-prepare-the-cluster-and-source-secret) → [2A. Configure federation](#2a-iam-workload-identity-federation-on-mk8s) → [3. Apply and verify](#3-apply-and-verify-the-sync) → [4. Consume and rotate](#4-consume-the-secret-and-verify-rotation) |
| **Service account credentials** — the existing authentication method | [1. Prepare](#1-prepare-the-cluster-and-source-secret) → [2B. Configure credentials](#2b-service-account-credentials) → [3. Apply and verify](#3-apply-and-verify-the-sync) → [4. Consume and rotate](#4-consume-the-secret-and-verify-rotation) |

Both paths were tested on MK8s `1.35.10`. Credentials synced on ESO `2.2.0`
and after upgrading to `2.15.0`. Federation synced on `2.15.0`.
See the [architecture diagram](#architecture) for the token exchange. For a store
already in use, follow [migration and rollback](#migrate-or-roll-back-an-existing-store).

### 1. Prepare the cluster and source secret

Use a fresh MK8s cluster you can reach, a signed-in Nebius CLI, Bash, Terraform
1.12+, Helm, kubectl and jq. The following steps use a dedicated namespace and
ESO release. You need cluster administration rights and permission to create a
service account, group, membership, permit and the chosen authentication
credential. For an existing release, coordinate changes with its owner.

In the Nebius console, create a **test** SecretStash secret in the cluster's
project and region. Give it a nonempty key called `probe` and make that version
primary. Use a synthetic value. ESO copies **all** keys in the primary version
into the target. Choose a secret dedicated to this workload.

Start in the root of a checked-out Solutions Library revision that includes
this module. Keep the same Bash session through step 4. Substitute your three
resource IDs. The private working directory holds the caller's Terraform files,
state and kubeconfig outside the checkout. Run each block separately and continue
only when it succeeds. On a retry, resume at the failed command. Reuse the
working directory, namespace, Helm release and IAM resources you already created.

```bash
set -o pipefail
set +x
umask 077
PROJECT_ID='project-...'
CLUSTER_ID='mk8scluster-...'
export TF_VAR_secret_id='mbsec-...'

LIBRARY=$(pwd -P)
WORK_DIR="$HOME/secretstash-quickstart"
mkdir -m 700 "$WORK_DIR" &&
  ln -s "$LIBRARY/modules" "$WORK_DIR/modules" &&
  mkdir "$WORK_DIR/app" && cd "$WORK_DIR/app"
```

Connect to the cluster and create the namespace for the new workload.

```bash
export KUBECONFIG="$WORK_DIR/kubeconfig"
export TF_VAR_kubeconfig="$KUBECONFIG"
nebius mk8s cluster get-credentials --id "$CLUSTER_ID" --external \
  --kubeconfig "$KUBECONFIG" --context-name secretstash-quickstart &&
  kubectl config use-context secretstash-quickstart &&
  kubectl cluster-info && kubectl create namespace my-app
```

Use `--internal` if you reach the API through the cluster's private endpoint.
Create the dedicated Nebius reader and **grant it access to this secret ID
only**. The caller owns these IAM resources. The module never grants cloud
permissions.

```bash
READER_ID=$(nebius iam service-account create --parent-id "$PROJECT_ID" \
  --name my-app-secretstash-reader --format jsonpath='{.metadata.id}') &&
GROUP_ID=$(nebius iam group create --parent-id "$PROJECT_ID" \
  --name my-app-secretstash-readers --format jsonpath='{.metadata.id}') &&
test -n "$READER_ID" && test -n "$GROUP_ID" &&
nebius iam group-membership create --parent-id "$GROUP_ID" --member-id "$READER_ID" &&
nebius iam access-permit create --parent-id "$GROUP_ID" \
  --resource-id "$TF_VAR_secret_id" --role mysterybox.payload-viewer
```

If resuming in a new shell, recover the two IDs with the corresponding
`nebius iam service-account get-by-name` and `nebius iam group get-by-name`
commands using the same project and names. Check the existing membership and
permit before resuming.

Save the following as `providers.tf` in `$WORK_DIR/app`. Both providers use the
same kubeconfig as kubectl.

```hcl
terraform {
  required_version = ">= 1.12.0"
  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "= 3.6.0"
    }
    kubectl = {
      source  = "gavinbunney/kubectl"
      version = "= 1.19.0"
    }
  }
}

variable "kubeconfig" { type = string }
variable "secret_id" { type = string }

provider "kubernetes" { config_path = var.kubeconfig }
provider "kubectl" { config_path = var.kubeconfig }
```

Complete **one** of the following two paths.

<a id="iam-workload-identity-federation-on-mk8s"></a>
### 2A. IAM workload identity federation on MK8s

**Install the operator and its matching CRDs.** Federation requires ESO
**2.10.0 or later**. This walkthrough pins 2.15.0 and disables the chart's
cluster-wide TokenRequest permission. The module will give the controller
a namespaced TokenRequest grant for the named reader. Other RBAC grants are additive.
[Nebius ESO requirement](https://docs.nebius.com/secretstash/kubernetes#install-eso)

```bash
ESO_VERSION=2.15.0
AUTH_FIELD=workloadIdentity
helm install external-secrets external-secrets --repo https://charts.external-secrets.io \
  --namespace external-secrets --create-namespace --version "$ESO_VERSION" \
  --set installCRDs=true --set rbac.serviceAccountTokenCreate=false \
  --set serviceAccount.name=external-secrets --wait --timeout 5m
```

**Trust this cluster and reader.** Compare the cluster's advertised issuer
with the issuer for your MK8s cluster ID. Bind exactly the reader account in
`my-app` to the dedicated Nebius account. No private key or bootstrap
credentials Secret is needed.

```bash
export TF_VAR_reader_id="$READER_ID"
(
  set -e
  ISSUER=$(kubectl get --raw /.well-known/openid-configuration | jq -er .issuer)
  if [[ "$ISSUER" != "https://oidc.mk8s.api.nebius.cloud/$CLUSTER_ID" ]]; then
    echo 'Unexpected MK8s issuer. Check the cluster ID and kubeconfig.' >&2
    exit 1
  fi
  nebius iam federated-credentials create --parent-id "$PROJECT_ID" \
    --name my-app-secretstash-reader --subject-id "$READER_ID" \
    --oidc-provider-issuer-url "$ISSUER" \
    --federated-subject-id system:serviceaccount:my-app:secretstash-reader
)
```

**Configure the namespaced store.** Save this as `main.tf`. The module creates
the Kubernetes reader ServiceAccount, Role and RoleBinding in `my-app`, the
SecretStore and the ExternalSecret. Omit the two credentials inputs. Wrappers
can forward `null`, empty strings or whitespace for either input. A nonblank
credentials Secret name or key conflicts with federation. Continue with [step 3](#3-apply-and-verify-the-sync).

```hcl
variable "reader_id" { type = string }

module "app_secret" {
  source = "../modules/external-secret-mysterybox"

  namespace            = "my-app"
  secret_store_name    = "nebius-mysterybox"
  target_secret_name   = "my-app-secret"
  mysterybox_secret_id = var.secret_id

  workload_identity = {
    service_account_name   = "secretstash-reader"
    iam_service_account_id = var.reader_id
    token_request = {
      controller_namespace            = "external-secrets"
      controller_service_account_name = "external-secrets"
    }
  }
}
```

<a id="service-account-credentials"></a>
### 2B. Service account credentials

**Install ESO and its matching CRDs.** This example uses the operator module's
existing 2.2.0 default. Existing credential-based deployments keep their
current chart pin and inputs. Credentials also work with 2.15.0.

```bash
ESO_VERSION=2.2.0
AUTH_FIELD=serviceAccountCredsSecretRef
helm install external-secrets external-secrets --repo https://charts.external-secrets.io \
  --namespace external-secrets --create-namespace --version "$ESO_VERSION" \
  --set installCRDs=true --wait --timeout 5m
```

**Create the bootstrap Secret before applying Terraform.** Choose an expiry
under your key-rotation policy. Enter a future UTC time as `YYYY-MM-DDThh:mm:ssZ`.
The subshell removes its private temporary credentials file when it exits.
The Kubernetes Secret contains the private key.
`subject-credentials.json` is the data key ESO looks up inside that Secret.

```bash
(
  set -e
  read -r -p 'Key expiry (future UTC timestamp in RFC3339): ' KEY_EXPIRY
  test -n "$KEY_EXPIRY"
  KEY_DIR=$(mktemp -d)
  trap 'rm -f -- "$KEY_DIR/subject-credentials.json"; rmdir -- "$KEY_DIR"' EXIT
  nebius iam auth-public-key generate --service-account-id "$READER_ID" \
    --output-format service-account-json --expires-at "$KEY_EXPIRY" \
    --output "$KEY_DIR/subject-credentials.json"
  kubectl -n my-app create secret generic nebius-mysterybox-sa-credentials \
    --from-file="subject-credentials.json=$KEY_DIR/subject-credentials.json"
)
```

Create and rotate this key outside Terraform. A `kubernetes_secret_v1`
resource containing `file("subject-credentials.json")` would put its contents
in state. If bootstrap fails after key generation, revoke the unused IAM key
before retrying. During normal rotation, verify a fresh sync using the new key
before revoking its predecessor.

**Configure the namespaced store.** Save this as `main.tf`. ESO reads the
bootstrap Secret from `my-app`. The store, ExternalSecret and target Secret
keep the same names as the federation example.

```hcl
module "app_secret" {
  source = "../modules/external-secret-mysterybox"

  namespace                               = "my-app"
  secret_store_name                       = "nebius-mysterybox"
  target_secret_name                      = "my-app-secret"
  mysterybox_secret_id                    = var.secret_id
  service_account_credentials_secret_name = "nebius-mysterybox-sa-credentials"
  service_account_credentials_secret_key  = "subject-credentials.json"
}
```

### 3. Apply and verify the sync

**Check the running controller and installed API before planning.** Wait for
the release, check the image tag on its Ready controller pods against the pin
from step 2, and ask the API server for the auth field in its served v1 CRD.
Terraform manages the store and cannot infer the version of an independently
installed ESO. This image check expects a version tag. For digest-only images,
replace the tag check with verification that the running digest matches the
approved release before continuing. Keep the CRD check.

```bash
(
  set -e
  kubectl -n external-secrets rollout status deployment/external-secrets --timeout=3m
  kubectl -n external-secrets get pods \
    -l app.kubernetes.io/name=external-secrets,app.kubernetes.io/instance=external-secrets \
    -o json | jq -e --arg version "$ESO_VERSION" --arg auth "$AUTH_FIELD" '
      [.items[] | select(.metadata.deletionTimestamp == null)
       | select(any(.status.conditions[]?; .type == "Ready" and .status == "True"))
       | .spec.containers[] | select(.name == "external-secrets") | .image]
      | select(length > 0 and all(.[]; endswith(":v" + $version)))
      | if $auth == "workloadIdentity" and ($version | split(".") | map(tonumber)) < [2,10,0]
        then error("Federation requires ESO 2.10.0 or later") else . end'
  kubectl wait --for=condition=Established --timeout=2m \
    crd/secretstores.external-secrets.io crd/externalsecrets.external-secrets.io
  kubectl explain "secretstore.spec.provider.nebiusmysterybox.auth.$AUTH_FIELD" \
    --api-version=external-secrets.io/v1
  terraform init
  terraform validate
  terraform plan -out=sync.tfplan
)
```

**Review the plan produced by the successful preflight above, then apply it.**
The operator should report a valid store and a successful first sync.

```bash
(
  set -e
  terraform apply sync.tfplan
  kubectl -n my-app wait --for=condition=Ready --timeout=3m secretstore/nebius-mysterybox
  kubectl -n my-app wait --for=condition=Ready --timeout=3m externalsecret/my-app-secret
  kubectl -n my-app get secretstore nebius-mysterybox -o json | jq -e --arg auth "$AUTH_FIELD" '
    .spec.provider.nebiusmysterybox.auth | select(keys == [$auth])'
  kubectl -n my-app get externalsecret my-app-secret \
    -o jsonpath='{.status.conditions[?(@.type=="Ready")].reason}{"\n"}'
  kubectl -n my-app get secret my-app-secret
)
```

Expect the chosen auth reference, `SecretSynced`, and an `Opaque` Secret.

<details>
<summary>Verify that ESO used workload identity (federation only)</summary>

Check that ESO can request a token for the reader and is denied for another
account in the same namespace. Also verify that the bootstrap Secret is absent
and the dedicated IAM reader has zero keys.

```bash
(
  set -e
  [[ "$AUTH_FIELD" == workloadIdentity ]] || exit 0
  check_token_request() {
    jq -n --arg reader "$1" '{
      apiVersion: "authorization.k8s.io/v1", kind: "SelfSubjectAccessReview",
      spec: {resourceAttributes: {verb: "create", resource: "serviceaccounts",
        subresource: "token", namespace: "my-app", name: $reader}}
    }' |
    kubectl --as=system:serviceaccount:external-secrets:external-secrets \
      --as-group=system:serviceaccounts --as-group=system:serviceaccounts:external-secrets \
      --as-group=system:authenticated create --raw /apis/authorization.k8s.io/v1/selfsubjectaccessreviews -f - |
    jq -e --argjson expected "$2" '.status |
      if (.evaluationError // "") != "" then error(.evaluationError) else .allowed == $expected end'
  }
  check_token_request secretstash-reader true
  check_token_request default false
  BOOTSTRAP=$(kubectl -n my-app get secret nebius-mysterybox-sa-credentials --ignore-not-found -o name)
  test -z "$BOOTSTRAP"
  nebius iam auth-public-key list-by-account --account-service-account-id "$READER_ID" \
    --format json | jq -e '. == {} or . == {items: []}'
)
```

</details>

### 4. Consume the secret and verify rotation

This test Pod uses the namespace's default Kubernetes service account and mounts
the target Secret read-only. It needs no Nebius permissions. The commands confirm the
mounted `probe` key is readable without printing the value or writing it to logs.

```bash
kubectl -n my-app apply -f - <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: secretstash-check
spec:
  automountServiceAccountToken: false
  securityContext:
    runAsNonRoot: true
    runAsUser: 65534
    fsGroup: 65534
    seccompProfile: {type: RuntimeDefault}
  containers:
  - name: check
    image: busybox:1.36.1
    command: ["sleep", "3600"]
    securityContext:
      allowPrivilegeEscalation: false
      readOnlyRootFilesystem: true
      capabilities: {drop: [ALL]}
    volumeMounts:
    - {name: app-secret, mountPath: /run/app-secret, readOnly: true}
  volumes:
  - name: app-secret
    secret:
      secretName: my-app-secret
      defaultMode: 0440
      items: [{key: probe, path: probe}]
YAML
```

After the test Pod is created, take a baseline before promoting the next version.

```bash
unset BEFORE_UID BEFORE_DIGEST
mounted_digest() { kubectl -n my-app exec secretstash-check -- sha256sum /run/app-secret/probe; }
secret_uid() { kubectl -n my-app get secret my-app-secret -o jsonpath='{.metadata.uid}'; }
refresh_time() { kubectl -n my-app get externalsecret my-app-secret -o json | jq -er .status.refreshTime; }
kubectl -n my-app wait --for=condition=Ready --timeout=3m pod/secretstash-check &&
  kubectl -n my-app exec secretstash-check -- test -s /run/app-secret/probe &&
  BEFORE_UID=$(secret_uid) && BEFORE_DIGEST=$(mounted_digest) &&
  test -n "$BEFORE_UID" && test -n "$BEFORE_DIGEST"
```

In the Nebius console, create a version of the same secret with a **different**
nonempty `probe` value and make it primary. ESO follows the primary version
at its refresh interval (default `1h`). To verify now, request a refresh and
allow up to five minutes for the Secret volume projection to update. Keep shell
tracing off so the comparison stays private.

```bash
(
  set -e
  test -n "${BEFORE_UID:?Capture the target UID first}"
  test -n "${BEFORE_DIGEST:?Capture the mounted key digest first}"
  BEFORE_REFRESH=$(refresh_time)
  sleep 1  # ESO reports refreshTime to the second.
  kubectl -n my-app annotate externalsecret my-app-secret force-sync="$(date +%s)-$RANDOM" --overwrite
  for ((i=0; i<60; i++)); do
    AFTER_REFRESH=$(refresh_time)
    AFTER_DIGEST=$(mounted_digest)
    if [[ -n "$AFTER_REFRESH" && "$AFTER_REFRESH" > "$BEFORE_REFRESH" && "$AFTER_DIGEST" != "$BEFORE_DIGEST" ]]; then
      break
    fi
    sleep 5
  done
  test -n "$AFTER_REFRESH"
  [[ "$AFTER_REFRESH" > "$BEFORE_REFRESH" ]]
  test -n "$AFTER_DIGEST"
  test "$AFTER_DIGEST" != "$BEFORE_DIGEST"
  test "$(secret_uid)" = "$BEFORE_UID"
  kubectl -n my-app wait --for=condition=Ready --timeout=30s externalsecret/my-app-secret
  echo 'The mounted key changed, ESO refreshed, and the target Secret kept its UID.'
  kubectl -n my-app delete pod secretstash-check
)
```

Volume mounts receive updates asynchronously. Applications that read Secrets
through environment variables need a restart. Setting `mysterybox_secret_version`
pins a version and stops the target from following future primary versions.

## Architecture

![ESO obtains a short-lived token for the Kubernetes reader, exchanges it with Nebius IAM and refreshes the workload's Secret from SecretStash.](../../.assets/secretstash-workload-identity.svg)

With credentials, ESO uses a private key stored in a bootstrap Kubernetes
Secret. With federation, IAM trusts the cluster issuer and exact Kubernetes
service account. ESO exchanges the reader's short-lived Kubernetes token for a Nebius IAM access token. Both methods
write an ordinary Kubernetes Secret. Restrict who can read Secrets and create
workloads in the namespace, and configure encryption at rest. A principal that
can create Pods there may select the federated reader or mount the target
Secret. [Kubernetes RBAC guidance](https://kubernetes.io/docs/concepts/security/rbac-good-practices/#workload-creation)

## Granting access to SecretStash payloads

The caller creates the permit at the resource scope below for either auth
method. **Prefer a single secret ID** and a dedicated reader. A wider permit
allows access to additional cloud secrets even though a given ExternalSecret
syncs only `mysterybox_secret_id`.

| Required access | `--resource-id` | Group parent |
| --- | --- | --- |
| One secret | The secret ID (`mbsec-…`) | Its project or tenant |
| Several named secrets | One permit per secret ID | Their project, or their shared tenant across projects |
| All secrets in a project | Project ID | That project or its tenant |
| All secrets in a tenant | Tenant ID | That tenant |

Use the group and membership commands in step 1 with the indicated parent.
For each resource, run `nebius iam access-permit create --parent-id "$GROUP_ID" --resource-id "$RESOURCE_ID" --role mysterybox.payload-viewer`.
For cross-project access, use a tenant group and grant the exact secret ID in
the other project. A tenant-wide permit applies throughout that tenant. The
reader and the secret must be in the same tenant and region. The ESO setup
guide uses `mysterybox.payload-viewer` and the role catalog lists
`secretstash.payload-viewer`. [Nebius ESO setup](https://docs.nebius.com/mysterybox/kubernetes#grant-a-nebius-ai-cloud-service-account-access-to-the-secret) · [IAM roles](https://docs.nebius.com/iam/authorization/roles#secretstash) · [Custom groups](https://docs.nebius.com/iam/authorization/groups/manage#setting-up-custom-groups) · [Regional access](https://docs.nebius.com/mysterybox/overview#secrets-and-versions)

## Migrate or roll back an existing store

**Before the first switch**, set these four names to match the existing deployment
and capture the target UID. Use `clustersecretstore/<name>` for a cluster store.

```bash
NS=my-app
STORE=secretstore/nebius-mysterybox
EXTERNAL=my-app-secret
TARGET=my-app-secret
ORIGINAL_UID=$(kubectl -n "$NS" get secret "$TARGET" -o json | jq -er .metadata.uid)
```

<details>
<summary>Define the verification command once before switching</summary>

Run `verify_switch` **after each apply**. It checks the live auth method, requests
a new sync, and waits for a later successful refresh with the original target UID.

```bash
verify_switch() (
  set -e -o pipefail
  test -n "${ORIGINAL_UID:?Capture the original target UID before switching}"
  kubectl -n "$NS" wait --for=condition=Ready --timeout=3m "$STORE"
  kubectl -n "$NS" get "$STORE" -o json | jq -e --arg auth "$1" \
    '.spec.provider.nebiusmysterybox.auth | keys == [$auth]'
  previous=$(kubectl -n "$NS" get externalsecret "$EXTERNAL" -o json | jq -er .status.refreshTime)
  sleep 1
  kubectl -n "$NS" annotate externalsecret "$EXTERNAL" force-sync="$(date +%s)-$RANDOM" --overwrite
  for ((i=0; i<60; i++)); do
    state=$(kubectl -n "$NS" get externalsecret "$EXTERNAL" -o json)
    if jq -e --arg previous "$previous" '.status | .refreshTime > $previous and
      any(.conditions[]?; .type == "Ready" and .status == "True" and .reason == "SecretSynced")' \
      <<<"$state" >/dev/null; then
      kubectl -n "$NS" get secret "$TARGET" -o json | jq -e --arg uid "$ORIGINAL_UID" '.metadata.uid == $uid'
      echo "Verified $1, a fresh sync and the original target UID."
      exit 0
    fi
    sleep 3
  done
  echo 'Timed out waiting for a fresh successful sync.' >&2
  exit 1
)
```

</details>

1. Inventory stores that share your release. Before disabling cluster-wide
   TokenRequest permissions, grant each token-based store the scoped Role and
   RoleBinding it requires. Upgrade the existing operator **through its current
   owner** and install matching CRDs. In step 3's version and CRD checks, use
   your release's controller namespace, deployment and labels. Set `AUTH_FIELD`
   to `workloadIdentity`. A credential-backed store can keep
   syncing on the upgraded release.
2. Prepare the exact IAM trust in step 2A. Set `workload_identity` in the existing module
   call and remove both credentials inputs. Keep the namespace, store,
   ExternalSecret and target names. Review a saved plan for an in-place store
   change and the expected reader/RBAC additions before applying.
3. Keep the bootstrap Secret and its valid IAM key through verification.
   Run `verify_switch workloadIdentity` in the same shell and check the
   consuming workload. After the rollback window, remove the old bootstrap
   Secret and revoke its key if no other store uses them.
4. **To roll back**, first confirm the bootstrap Secret exists and its IAM key
   is usable. Recreate them out of band if retired. Remove `workload_identity`,
   restore the original two credentials inputs and apply the reviewed plan.
   Keep the upgraded operator and CRDs. Run `verify_switch serviceAccountCredsSecretRef`. Retire unused
   caller-managed IAM trust once no store needs it.

## Module reference

The Terraform path `modules/external-secret-mysterybox`, `mysterybox_*` inputs
and ESO provider key `nebiusmysterybox` retain their existing names. The caller
manages the cloud secret, IAM resources and operator. The module creates the
ExternalSecret and optionally the namespace, store and reader/RBAC. ESO owns
the resulting Kubernetes Secret. Pass `module.app_secret.secret_name` to the
consumer. [All inputs](variables.tf) · [All outputs](outputs.tf) · [Operator installation module](../external-secrets-operator/README.md)

- Use the default namespaced `SecretStore` for one application. Use
  `create_secret_store = false` to reference a caller-managed store and
  configure its authentication there. A module-managed `ClusterSecretStore`
  has no namespace restrictions. To share a store across selected namespaces,
  manage it in the caller and set `spec.conditions`.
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
