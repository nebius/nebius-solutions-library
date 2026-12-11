# Switch an existing Terraform-managed store to workload identity

Use this walkthrough for a store managed by this module. Work in the Terraform root and state that own it. Keep the module address and Kubernetes resource names. Keep the bootstrap Secret and IAM key usable until the rollback window closes. For a shared `ClusterSecretStore`, coordinate the change with its owner and every consumer. Keep its allowed application namespaces and any CA reference unchanged. [Cluster-wide stores](../README.md#cluster-wide-stores)

## Before changing the store

1. **Record the credentials reference and key expiry.** Save the bootstrap Secret name and entry name from the module call in your change record. Ask the IAM key issuer to confirm the public key ID is active and its expiry covers the rollback window. Record that ID and expiry. For a `ClusterSecretStore`, also record the Kubernetes namespace containing that Secret and, if used, the namespace containing the custom CA Secret. You will need those namespaces even if your old module call omitted them.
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

3. **Set the names from your deployment.** Use the current store, ExternalSecret and application Secret names. For a cluster-wide store, enter `clustersecretstore/<existing-store-name>` for `STORE`. `NS` is still the application namespace.

   ```bash
   NS=my-app
   STORE=secretstore/nebius-mysterybox
   EXTERNAL=my-app-secret
   TARGET=my-app-secret
   ```

4. **Save the target Secret’s original UID.** Copy the UID printed below into your change record with the context, namespace and target name before applying anything. This lets you detect a replacement even if rollback happens in a different shell. If Kubernetes returns `NotFound` because an earlier apply never produced the target, continue to step 5. You will record its first UID in step 6.

   ```bash
   ORIGINAL_UID=$(k -n "$NS" get secret "$TARGET" -o jsonpath='{.metadata.uid}') &&
     test -n "$ORIGINAL_UID" && printf '%s\n' "$ORIGINAL_UID"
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
     test "$auth" = "$1" || { echo "Expected authentication method $1." >&2; exit 1; }
     previous=$(k -n "$NS" get externalsecret "$EXTERNAL" -o jsonpath='{.status.refreshTime}')
     test -n "$previous"
     sleep 1
     k -n "$NS" annotate externalsecret "$EXTERNAL" force-sync="$(date +%s)-$RANDOM" --overwrite
     for ((i=0; i<60; i++)); do
       status=$(k -n "$NS" get externalsecret "$EXTERNAL" -o jsonpath='{.status.refreshTime}{" "}{range .status.conditions[?(@.type=="Ready")]}{.status}{" "}{.reason}{end}')
       read -r refreshed ready reason <<<"$status"
       if [[ "$refreshed" > "$previous" && "$ready" = True && "$reason" = SecretSynced ]]; then
         uid=$(k -n "$NS" get secret "$TARGET" -o jsonpath='{.metadata.uid}')
         test "$uid" = "$ORIGINAL_UID" || { echo 'The target Secret UID changed.' >&2; exit 1; }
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

6. **Verify sync with the current credentials.** If an older `ClusterSecretStore` is missing its reference namespaces, repair it while it still uses credentials. Namespaced stores can go straight to the sync check below.

   1. In the owning module call, select the updated module revision. Set `service_account_credentials_secret_namespace` to the bootstrap Secret’s namespace from step 1. If using a custom CA, set `ca_provider_secret_namespace` to the CA Secret’s namespace.
   2. Run `terraform init` and `terraform plan -out=store-namespaces.tfplan`. For an existing store, expect an in-place update to its Secret references. If Kubernetes rejected the old store before it was created, expect Terraform to create the store and any missing ExternalSecret. Investigate any replacement before applying.
   3. Apply the reviewed plan with `terraform apply store-namespaces.tfplan`.

   If step 4 found no target, run `k -n "$NS" wait --for=condition=Ready --timeout=3m "externalsecret/$EXTERNAL"` to wait for the first sync. Then run the UID command from step 4 and save the result.

   Run `verify_switch serviceAccountCredsSecretRef`. Continue after it reports a fresh sync and the original UID. ESO can reuse a cached IAM access token for this read.

## Prepare the operator

If the release owner already supplies a compatible controller, matching CRDs and scoped TokenRequest permissions, continue at step 10. The Terraform upgrade below uses ESO `2.15.0`.

7. **Update the existing operator configuration.** In its owning Terraform root, set the chart and CRD versions together. Preserve the release's other values. Before disabling the cluster-wide TokenRequest permission, give other affected stores their scoped grants. If another team owns the release or CRDs, have that owner apply these settings. [Operator module settings](../../external-secrets-operator/README.md#secretstash-authentication)
8. **Plan the operator upgrade.** Run `terraform plan -out=eso-upgrade.tfplan`. Check the displayed plan for an in-place upgrade of the existing release. Stop on an unexpected replacement. For any failed plan in this guide, choose a fresh plan filename for the retry.
9. **Apply the reviewed operator plan.** Run `terraform apply eso-upgrade.tfplan` in the operator root.
10. **Check the running controller and installed API.** In the Bash shell from step 2, enter the ESO controller's namespace (press Enter for `external-secrets`).

    ```bash
    read -r -p 'ESO controller namespace [external-secrets]: ' eso_namespace
    k -n "${eso_namespace:-external-secrets}" get pods \
      -o custom-columns='POD:.metadata.name,READY:.status.containerStatuses[*].ready,IMAGE:.status.containerStatuses[*].image'
    k explain "${STORE%%/*}.spec.provider.nebiusmysterybox.auth.workloadIdentity" --api-version=external-secrets.io/v1
    ```

    Find the ESO controller pod in the list. Confirm its container is Ready and its image is `2.10.0` or later. If you see an image digest without a version, ask the release owner to confirm it. The last command must show the workload identity field for the store kind selected in step 3.
11. **Confirm credentials still work.** Run `verify_switch serviceAccountCredsSecretRef` in the original shell before changing authentication.

## Change the existing module call

12. **Choose the IAM reader.** Prefer a dedicated service account with `secretstash.payload-viewer` on the single source secret. Federation gives the Kubernetes reader **all effective permissions** of the IAM account, including permissions from group memberships. Reuse the old account only after confirming that every grant is appropriate for this workload. If it is shared or has broader access, create a dedicated reader and keep the old one available for rollback. [Reader permissions](workload-identity.md#grant-the-reader-access-to-secretstash)

    To review an existing account, have its IAM owner list the reader's group memberships and check the role and resource scope of each group's permits, covering every result page. [List group memberships](https://docs.nebius.com/cli/reference/iam/group-membership/list-member-of) · [List group permits](https://docs.nebius.com/cli/reference/iam/access-permit/list)

13. **Bind the reader and configure the existing module.** In the caller, bind the IAM reader to the issuer verified in step 2 and the exact Kubernetes ServiceAccount in the reader’s namespace. For a namespaced store this is the application namespace. Set `workload_identity` in the existing module call with that reader and the ESO controller names. [IAM trust](../examples/workload-identity/iam.tf) · [Module call](../examples/workload-identity/main.tf)
14. **Remove the credentials reference inputs from that same call.** Omit the Secret name, key and any `service_account_credentials_secret_namespace`. Wrappers may still forward a null, empty or whitespace-only name and key with federation. Keep the actual bootstrap Secret in Kubernetes.
15. **Initialize the store's Terraform root.** Run `terraform init` in the root that owns the store, using a module revision that includes federation.
16. **Validate the configuration.** Run `terraform validate`.
17. **Plan the switch.** Run `terraform plan -out=secretstash-migrate.tfplan`. Expect an in-place store update plus any new IAM and Kubernetes reader resources. Stop if the store or ExternalSecret would be replaced.
18. **Apply the reviewed plan.** Run `terraform apply secretstash-migrate.tfplan`.
19. **Verify federation.** Run `verify_switch workloadIdentity`. Expect a fresh successful sync and the original target UID.

## Roll back if needed

In a new terminal, repeat preparation steps 2, 3 and 5 to restore the original cluster, resource names and verification function. Set the baseline from the saved change record with `read -r -p 'Original target Secret UID from the change record: ' ORIGINAL_UID`. Reading the current UID here would hide a replacement.

1. **Confirm the rollback key is usable.** Have the issuer check the public key ID and expiry recorded in preparation step 1. If it expired or was revoked, install valid replacement credentials in the same bootstrap Secret before switching back. Ask the issuer for the maximum lifetime of an IAM access token. You will use it in step 7. [Renew an expiring reader key](service-account-key.md#renew-an-expiring-reader-key)
2. **Remove `workload_identity` from the existing module call.** Keep the upgraded operator and its CRDs.
3. **Restore the saved credentials reference.** Set the original name and key, plus the original Secret namespace for a cluster-wide store.
4. **Plan the rollback.** Run `terraform plan -out=secretstash-rollback.tfplan`. Expect the store to switch in place. Keep any IAM resources still used by other workloads.
5. **Apply the reviewed rollback plan.** Run `terraform apply secretstash-rollback.tfplan`.
6. **Verify the restored credentials flow.** Run `verify_switch serviceAccountCredsSecretRef`. Expect a fresh successful sync and the original target UID.
7. **Confirm the key can obtain fresh access.** ESO can complete step 6 with an IAM access token it obtained earlier using the same key. Once the token lifetime from step 1 has elapsed since rollback, run `verify_switch serviceAccountCredsSecretRef` again. Keep the federation trust available until this check succeeds.

After the rollback window, the resource owner can retire the unused auth method. For federation, that means revoking the old key and removing its bootstrap Secret once no other consumer uses them. For credentials, remove the unused federation trust from its owning Terraform configuration.
