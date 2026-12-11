mock_provider "kubernetes" {}
mock_provider "kubectl" {}

variables {
  namespace            = "app-1"
  secret_store_kind    = "ClusterSecretStore"
  secret_store_name    = "secretstash"
  target_secret_name   = "app.credentials"
  mysterybox_secret_id = "mbsec-test"
  workload_identity = {
    service_account_name   = "secretstash-reader"
    iam_service_account_id = "serviceaccount-test"
  }
}

run "omit_conditions_by_default" {
  command = plan

  assert {
    condition     = !contains(keys(yamldecode(kubectl_manifest.secret_store[0].yaml_body).spec), "conditions")
    error_message = "Existing ClusterSecretStore configurations must keep their original namespace access."
  }
}

run "render_exact_namespace_allowlist" {
  command = plan

  variables {
    cluster_store_allowed_namespaces = ["ops", "app-1", "ops"]
  }

  assert {
    condition = yamldecode(kubectl_manifest.secret_store[0].yaml_body).spec.conditions == [
      { namespaces = ["app-1", "ops"] }
    ]
    error_message = "A managed ClusterSecretStore must allow only the literal namespaces supplied by the caller."
  }
}

run "reject_allowlist_on_namespaced_store" {
  command = plan

  variables {
    secret_store_kind                = "SecretStore"
    cluster_store_allowed_namespaces = ["app-1"]
  }

  expect_failures = [var.cluster_store_allowed_namespaces]
}

run "reject_allowlist_on_store_owned_elsewhere" {
  command = plan

  variables {
    create_secret_store              = false
    workload_identity                = null
    cluster_store_allowed_namespaces = ["app-1"]
  }

  expect_failures = [var.cluster_store_allowed_namespaces]
}

run "reject_empty_allowlist" {
  command = plan

  variables { cluster_store_allowed_namespaces = [] }

  expect_failures = [var.cluster_store_allowed_namespaces]
}

run "reject_allowlist_without_external_secret_namespace" {
  command = plan

  variables { cluster_store_allowed_namespaces = ["ops"] }

  expect_failures = [var.cluster_store_allowed_namespaces]
}

run "reject_nonliteral_namespace" {
  command = plan

  variables { cluster_store_allowed_namespaces = ["app-1", "team-*"] }

  expect_failures = [var.cluster_store_allowed_namespaces]
}

run "reject_padded_namespace_and_secret_name" {
  command = plan

  variables {
    namespace          = " app-1"
    target_secret_name = "app.credentials "
  }

  expect_failures = [var.namespace, var.target_secret_name]
}

run "reject_invalid_namespace_label_and_secret_subdomain" {
  command = plan

  variables {
    namespace          = "app.team"
    target_secret_name = "app..credentials"
  }

  expect_failures = [var.namespace, var.target_secret_name]
}

run "reject_overlong_namespace_and_secret_name" {
  command = plan

  variables {
    namespace          = format("%064d", 0)
    target_secret_name = format("%0254d", 0)
  }

  expect_failures = [var.namespace, var.target_secret_name]
}
