# Switch an existing Terraform-managed store to workload identity

Use this walkthrough for a namespaced `SecretStore` managed by this module. Work in the Terraform root and state that own it. Keep the module address and Kubernetes resource names. Keep the bootstrap Secret and IAM key usable until the rollback window closes. For a shared `ClusterSecretStore`, its owner must configure the namespace of the credentials Secret before upgrading to ESO 2.15.0 or planning a credentials rollback. [Cluster-wide stores](../README.md#cluster-wide-stores)

## Before changing the store

1. **Record the old credentials reference.** Save the existing values of `service_account_credentials_secret_name` and `service_account_credentials_secret_key` from the module call. These are names, safe to record for rollback.
2. **Verify which cluster will issue the reader's tokens.** In Bash, enter the kubeconfig path and context used by the store's Terraform provider, then the same MK8s cluster ID you will use for IAM trust. This check requires kubectl and Mike Farah yq v4. Continue only if it prints `true` and exits successfully. On a mismatch or connection error, correct the inputs and rerun this step.

   ```bash
   read -r -p 'Kubeconfig path: ' kubeconfig
   read -r -p 'Kubeconfig context: ' context
   read -r -p 'MK8s cluster ID for IAM trust: ' cluster_id
   k() { kubectl --kubeconfig "${kubeconfig:?}" --context "${context:?}" "$@"; }
   set -o pipefail
   k get --raw /.well-known/openid-configuration |
     EXPECTED="https://oidc.mk8s.api.nebius.cloud/${cluster_id:?}" yq -p=json -e '.issuer == strenv(EXPECTED)'
   ```

3. **Set the names from your deployment.** Use the current store, ExternalSecret and application Secret names.

   ```bash
   NS=my-app
   STORE=secretstore/nebius-mysterybox
   EXTERNAL=my-app-secret
   TARGET=my-app-secret
   ```

4. **Record the target Secret's UID.** Keep this Bash session open so you can verify the same object survives both changes.

   ```bash
   ORIGINAL_UID=$(k -n "$NS" get secret "$TARGET" -o jsonpath='{.metadata.uid}') && test -n "$ORIGINAL_UID"
   ```

5. **Load the sync check.** Expand the command and paste it into the same terminal. It checks the store's current auth method, asks ESO to refresh, and compares the live UID after ESO reports a newer successful sync. It prints no payload.

   <details>
   <summary>Show the verification command</summary>

   ```bash
   verify_switch() (
     set -e -o pipefail
     test -n "${ORIGINAL_UID:?Capture the original target UID before switching}"
     k -n "$NS" wait --for=condition=Ready --timeout=3m "$STORE"
     auth=$(k -n "$NS" get "$STORE" -o go-template='{{range $name, $_ := .spec.provider.nebiusmysterybox.auth}}{{println $name}}{{end}}')
     test "$auth" = "$1"
     previous=$(k -n "$NS" get externalsecret "$EXTERNAL" -o jsonpath='{.status.refreshTime}')
     test -n "$previous"
     sleep 1
     k -n "$NS" annotate externalsecret "$EXTERNAL" force-sync="$(date +%s)-$RANDOM" --overwrite
     for ((i=0; i<60; i++)); do
       status=$(k -n "$NS" get externalsecret "$EXTERNAL" -o jsonpath='{.status.refreshTime}{" "}{range .status.conditions[?(@.type=="Ready")]}{.status}{" "}{.reason}{end}')
       read -r refreshed ready reason <<<"$status"
       if [[ "$refreshed" > "$previous" && "$ready" = True && "$reason" = SecretSynced ]]; then
         uid=$(k -n "$NS" get secret "$TARGET" -o jsonpath='{.metadata.uid}')
         test "$uid" = "$ORIGINAL_UID"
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

6. **Verify the current credentials flow.** Run `verify_switch serviceAccountCredsSecretRef`. Continue after it reports a fresh sync and the original UID.

## Prepare the operator

If the release owner already supplies a compatible controller, matching CRDs and scoped TokenRequest permissions, continue at step 10. The Terraform upgrade below uses ESO `2.15.0`.

7. **Update the existing operator configuration.** In its owning Terraform root, set the chart and CRD versions together. Preserve the release's other values. Before disabling the cluster-wide TokenRequest permission, give other affected stores their scoped grants. If another team owns the release or CRDs, have that owner apply these settings. [Operator module settings](../../external-secrets-operator/README.md#secretstash-authentication)
8. **Plan the operator upgrade.** Run `terraform plan -out=eso-upgrade.tfplan`. Check the displayed plan for an in-place upgrade of the existing release. Stop on an unexpected replacement. For any failed plan in this guide, choose a fresh plan filename for the retry.
9. **Apply the reviewed operator plan.** Run `terraform apply eso-upgrade.tfplan` in the operator root.
10. **Check the installed API.** Run `k explain "${STORE%%/*}.spec.provider.nebiusmysterybox.auth.workloadIdentity" --api-version=external-secrets.io/v1`. Expect a field description.
11. **Confirm credentials still work.** Run `verify_switch serviceAccountCredsSecretRef` in the original shell before changing authentication.

## Change the existing module call

12. **Choose the IAM reader.** Prefer a dedicated service account with `secretstash.payload-viewer` on the single source secret. Federation gives the Kubernetes reader **all effective permissions** of the IAM account, including permissions from group memberships. Reuse the old account only after confirming that every grant is appropriate for this workload. If it is shared or has broader access, create a dedicated reader and keep the old one available for rollback. [Reader permissions](workload-identity.md#grant-the-reader-access-to-secretstash)

    To review an existing account, have its IAM owner list the reader's group memberships and check the role and resource scope of each group's permits, covering every result page. [List group memberships](https://docs.nebius.com/cli/reference/iam/group-membership/list-member-of) · [List group permits](https://docs.nebius.com/cli/reference/iam/access-permit/list)

13. **Bind the reader and configure the existing module.** In the caller, bind the IAM reader to the issuer verified in step 2 and the exact Kubernetes ServiceAccount in the application's namespace. Set `workload_identity` in the existing module call with that reader and the ESO controller names. [IAM trust](../examples/workload-identity/iam.tf) · [Module call](../examples/workload-identity/main.tf)
14. **Remove the two credentials reference inputs from that same call.** Keep the actual bootstrap Secret in Kubernetes.
15. **Initialize the store's Terraform root.** Run `terraform init` in the root that owns the store, using a module revision that includes federation.
16. **Validate the configuration.** Run `terraform validate`.
17. **Plan the switch.** Run `terraform plan -out=secretstash-migrate.tfplan`. Expect an in-place store update plus any new IAM and Kubernetes reader resources. Stop if the store or ExternalSecret would be replaced.
18. **Apply the reviewed plan.** Run `terraform apply secretstash-migrate.tfplan`.
19. **Verify federation.** Run `verify_switch workloadIdentity`. Expect a fresh successful sync and the original target UID.

## Roll back if needed

1. **Confirm the rollback key is usable.** Ask the issuer to verify that the original key is active and will cover the rollback window. If it expired, install replacement credentials in the same bootstrap Secret before switching back. While the store still uses federation, a successful sync only verifies federation. Rollback step 6 checks the restored credentials path. [Renew an expiring reader key](service-account-key.md#renew-an-expiring-reader-key)
2. **Remove `workload_identity` from the existing module call.** Keep the upgraded operator and its CRDs.
3. **Restore the two credentials reference inputs** recorded before migration.
4. **Plan the rollback.** Run `terraform plan -out=secretstash-rollback.tfplan`. Expect the store to switch in place. Keep any IAM resources still used by other workloads.
5. **Apply the reviewed rollback plan.** Run `terraform apply secretstash-rollback.tfplan`.
6. **Verify the restored credentials flow.** Run `verify_switch serviceAccountCredsSecretRef`. Expect a fresh successful sync and the original target UID.

After the rollback window, the resource owner can retire the unused auth method. For federation, that means revoking the old key and removing its bootstrap Secret once no other consumer uses them. For credentials, remove the unused federation trust from its owning Terraform configuration.
