"""Check the plans produced by the actual platform workload-secrets.tf caller."""

import json
import sys
from pathlib import Path

import yaml

STORE = 'module.workload_secret["app"].kubectl_manifest.secret_store[0]'
EXTERNAL = 'module.workload_secret["app"].kubectl_manifest.external_secret'
TRUST = 'nebius_iam_v1_federated_credentials.workload_secret["app"]'
ESO = "module.external_secrets[0].helm_release.this"
RBAC = {
    f'module.workload_secret["app"].{kind}.workload_identity["this"]'
    for kind in ("kubernetes_service_account_v1", "kubernetes_role_v1", "kubernetes_role_binding_v1")
}
LEGACY_AUTH = {"serviceAccountCredsSecretRef": {"name": "test-bootstrap", "key": "subject-credentials.json"}}
FEDERATED_AUTH = {
    "workloadIdentity": {"serviceAccountRef": {"name": "serverless-app"}, "iamServiceAccountID": "serviceaccount-test"}
}


def manifests(changes, auth, chart_version):
    store = yaml.safe_load(changes[STORE]["after"]["yaml_body"])
    external = yaml.safe_load(changes[EXTERNAL]["after"]["yaml_body"])
    assert store["metadata"] == {"name": "serverless-app", "namespace": "models"}
    assert store["spec"]["provider"]["nebiusmysterybox"]["auth"] == auth
    assert external["spec"]["secretStoreRef"] == {"kind": "SecretStore", "name": "serverless-app"}
    assert external["spec"]["target"]["name"] == "app-credentials"
    operator_chart(changes, chart_version)


def operator_chart(changes, chart_version):
    release = changes[ESO]["after"]
    assert release["version"] == chart_version
    values = [yaml.safe_load(value) for value in release["values"]]
    assert {"installCRDs": True} in values
    if chart_version == "2.15.0":
        assert {"rbac": {"serviceAccountTokenCreate": False}, "serviceAccount": {"name": "external-secrets"}} in values
    else:
        assert values == [{"installCRDs": True}]


def transition(changes, operation):
    actual = {address: change["actions"] for address, change in changes.items() if change["actions"] != ["no-op"]}
    assert actual == {STORE: ["update"], **{address: [operation] for address in RBAC | {TRUST}}}, actual


def main():
    events = [json.loads(row) for row in Path(sys.argv[1]).read_text().splitlines()]
    plans = {
        event["@testrun"]: {row["address"]: row["change"] for row in event["test_plan"]["resource_changes"]}
        for event in events
        if event["type"] == "test_plan"
    }
    empty = plans["empty_legacy_fleet"]
    assert not {ESO, STORE, EXTERNAL, TRUST}.intersection(empty)
    staged = plans["stage_federated_crds"]
    assert not {STORE, EXTERNAL, TRUST}.intersection(staged)
    operator_chart(staged, "2.15.0")
    print("   ok SecretStash chart staging without workload secrets")

    for name, chart in (("legacy_default", "2.2.0"), ("control_fallback", "2.15.0")):
        plan = plans[name]
        assert TRUST not in plan and not RBAC.intersection(plan)
        manifests(plan, LEGACY_AUTH, chart)
        print(f"   ok SecretStash {name}")

    migration = plans["migrate_hub"]
    transition(migration, "create")
    manifests(migration, FEDERATED_AUTH, "2.15.0")
    trust = migration[TRUST]["after"]
    assert trust["parent_id"] == "project-hub"
    assert trust["subject_id"] == "serviceaccount-test"
    assert trust["federated_subject_id"] == "system:serviceaccount:models:serverless-app"
    assert trust["oidc_provider"]["issuer_url"] == "https://oidc.mk8s.api.nebius.cloud/mk8scluster-hub"
    print("   ok SecretStash migrate_hub in place, with scoped federation")

    rollback = plans["rollback_hub"]
    transition(rollback, "delete")
    manifests(rollback, LEGACY_AUTH, "2.15.0")
    print("   ok SecretStash rollback_hub in place, with IAM trust and RBAC removed")


if __name__ == "__main__":
    main()
