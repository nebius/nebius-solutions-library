mock_provider "kubernetes" {}
mock_provider "kubectl" {}

variables {
  namespace            = "app"
  secret_store_name    = "secretstash"
  target_secret_name   = "app-credentials"
  mysterybox_secret_id = "mbsec-test"
}

run "credentials_remain_the_default" {
  command = plan

  variables {
    service_account_credentials_secret_name = " nebius-credentials "
    service_account_credentials_secret_key  = " subject-credentials.json "
  }

  assert {
    condition = yamldecode(kubectl_manifest.secret_store[0].yaml_body).spec.provider.nebiusmysterybox.auth == {
      serviceAccountCredsSecretRef = {
        name = "nebius-credentials"
        key  = "subject-credentials.json"
      }
    }
    error_message = "Existing callers must still render the same credentials Secret reference."
  }

  assert {
    condition     = length(kubernetes_service_account_v1.workload_identity) == 0
    error_message = "The credentials path must not create a federated service account."
  }
}

run "namespaced_workload_identity" {
  command = plan

  variables {
    workload_identity = {
      service_account_name   = "secretstash-reader"
      iam_service_account_id = "serviceaccount-test"
    }
    ca_provider_secret_name = "custom-ca"
  }

  assert {
    condition = yamldecode(kubectl_manifest.secret_store[0].yaml_body).spec.provider.nebiusmysterybox.auth == {
      workloadIdentity = {
        serviceAccountRef   = { name = "secretstash-reader" }
        iamServiceAccountID = "serviceaccount-test"
      }
    }
    error_message = "A namespaced store must use workload identity alone and resolve the ServiceAccount in its own namespace."
  }

  assert {
    condition     = yamldecode(kubectl_manifest.secret_store[0].yaml_body).spec.provider.nebiusmysterybox.caProvider.certSecretRef.name == "custom-ca"
    error_message = "The optional custom CA must also work with workload identity."
  }
}

run "workload_identity_with_blank_credentials" {
  command = plan

  variables {
    workload_identity = {
      service_account_name   = "secretstash-reader"
      iam_service_account_id = "serviceaccount-test"
    }
    service_account_credentials_secret_name = ""
    service_account_credentials_secret_key  = " \t "
  }

  assert {
    condition     = toset(keys(yamldecode(kubectl_manifest.secret_store[0].yaml_body).spec.provider.nebiusmysterybox.auth)) == toset(["workloadIdentity"])
    error_message = "A wrapper forwarding blank credentials must render only workload identity authentication."
  }
}

run "scope_managed_token_requests_to_one_service_account" {
  command = plan

  variables {
    create_namespace = true
    workload_identity = {
      service_account_name   = "secretstash-reader"
      iam_service_account_id = "serviceaccount-test"
      token_request = {
        controller_namespace            = "external-secrets"
        controller_service_account_name = "controller"
      }
    }
  }

  assert {
    condition = (
      kubernetes_service_account_v1.workload_identity["this"].metadata[0].namespace == "app" &&
      kubernetes_service_account_v1.workload_identity["this"].automount_service_account_token == false &&
      toset(one(kubernetes_role_v1.workload_identity["this"].rule).resource_names) == toset(["secretstash-reader"]) &&
      toset(one(kubernetes_role_v1.workload_identity["this"].rule).resources) == toset(["serviceaccounts/token"]) &&
      toset(one(kubernetes_role_v1.workload_identity["this"].rule).verbs) == toset(["create"])
    )
    error_message = "The reader role must grant only creation of tokens for the configured service account."
  }

  assert {
    condition = (
      one(kubernetes_role_binding_v1.workload_identity["this"].subject).kind == "ServiceAccount" &&
      one(kubernetes_role_binding_v1.workload_identity["this"].subject).name == "controller" &&
      one(kubernetes_role_binding_v1.workload_identity["this"].subject).namespace == "external-secrets"
    )
    error_message = "Only the configured ESO controller service account should receive the grant."
  }
}

run "cluster_store_with_explicit_identity_namespace" {
  command = plan

  variables {
    secret_store_kind = "ClusterSecretStore"
    workload_identity = {
      service_account_name      = "secretstash-reader"
      service_account_namespace = "identity"
      iam_service_account_id    = "serviceaccount-test"
    }
  }

  assert {
    condition = (
      yamldecode(kubectl_manifest.secret_store[0].yaml_body).kind == "ClusterSecretStore" &&
      yamldecode(kubectl_manifest.secret_store[0].yaml_body).spec.provider.nebiusmysterybox.auth.workloadIdentity.serviceAccountRef.namespace == "identity"
    )
    error_message = "A ClusterSecretStore must include the selected ServiceAccount namespace."
  }
}

run "cluster_store_with_default_identity_namespace" {
  command = plan

  variables {
    secret_store_kind = "ClusterSecretStore"
    workload_identity = {
      service_account_name   = "secretstash-reader"
      iam_service_account_id = "serviceaccount-test"
    }
  }

  assert {
    condition     = yamldecode(kubectl_manifest.secret_store[0].yaml_body).spec.provider.nebiusmysterybox.auth.workloadIdentity.serviceAccountRef.namespace == "app"
    error_message = "A ClusterSecretStore must use the module namespace when a ServiceAccount namespace is omitted."
  }
}

run "existing_store_requires_no_auth_inputs" {
  command = plan

  variables {
    create_secret_store = false
    secret_store_kind   = "ClusterSecretStore"
  }

  assert {
    condition = (
      length(kubectl_manifest.secret_store) == 0 &&
      yamldecode(kubectl_manifest.external_secret.yaml_body).spec.secretStoreRef == {
        kind = "ClusterSecretStore"
        name = "secretstash"
      }
    )
    error_message = "An ExternalSecret must still be able to reference an existing store."
  }
}

run "reject_workload_identity_for_existing_store" {
  command = plan

  variables {
    create_secret_store = false
    workload_identity = {
      service_account_name   = "secretstash-reader"
      iam_service_account_id = "serviceaccount-test"
      token_request = {
        controller_namespace            = "external-secrets"
        controller_service_account_name = "controller"
      }
    }
  }

  expect_failures = [var.workload_identity]
}

run "reject_null_namespace_and_target" {
  command = plan

  variables {
    namespace                               = null
    target_secret_name                      = null
    service_account_credentials_secret_name = "nebius-credentials"
    service_account_credentials_secret_key  = "subject-credentials.json"
  }

  expect_failures = [var.namespace, var.target_secret_name]
}

run "reject_empty_namespace_and_target" {
  command = plan

  variables {
    namespace                               = ""
    target_secret_name                      = ""
    service_account_credentials_secret_name = "nebius-credentials"
    service_account_credentials_secret_key  = "subject-credentials.json"
  }

  expect_failures = [var.namespace, var.target_secret_name]
}

run "reject_whitespace_namespace_and_target" {
  command = plan

  variables {
    namespace                               = " \t "
    target_secret_name                      = " \t "
    service_account_credentials_secret_name = "nebius-credentials"
    service_account_credentials_secret_key  = "subject-credentials.json"
  }

  expect_failures = [var.namespace, var.target_secret_name]
}

run "reject_missing_credentials_key" {
  command = plan

  variables {
    service_account_credentials_secret_name = "nebius-credentials"
  }

  expect_failures = [kubectl_manifest.secret_store]
}

run "reject_blank_credentials_name" {
  command = plan

  variables {
    service_account_credentials_secret_name = " "
    service_account_credentials_secret_key  = "subject-credentials.json"
  }

  expect_failures = [kubectl_manifest.secret_store]
}

run "reject_blank_credentials_key" {
  command = plan

  variables {
    service_account_credentials_secret_name = "nebius-credentials"
    service_account_credentials_secret_key  = ""
  }

  expect_failures = [kubectl_manifest.secret_store]
}

run "reject_mixed_authentication" {
  command = plan

  variables {
    workload_identity = {
      service_account_name   = "secretstash-reader"
      iam_service_account_id = "serviceaccount-test"
    }
    service_account_credentials_secret_name = "nebius-credentials"
    service_account_credentials_secret_key  = "subject-credentials.json"
  }

  expect_failures = [kubectl_manifest.secret_store]
}

run "reject_workload_identity_with_credentials_name_only" {
  command = plan

  variables {
    workload_identity = {
      service_account_name   = "secretstash-reader"
      iam_service_account_id = "serviceaccount-test"
    }
    service_account_credentials_secret_name = "nebius-credentials"
    service_account_credentials_secret_key  = " "
  }

  expect_failures = [kubectl_manifest.secret_store]
}

run "reject_workload_identity_with_credentials_key_only" {
  command = plan

  variables {
    workload_identity = {
      service_account_name   = "secretstash-reader"
      iam_service_account_id = "serviceaccount-test"
    }
    service_account_credentials_secret_key = "subject-credentials.json"
  }

  expect_failures = [kubectl_manifest.secret_store]
}

run "reject_cross_namespace_identity_for_a_namespaced_store" {
  command = plan

  variables {
    workload_identity = {
      service_account_name      = "secretstash-reader"
      service_account_namespace = "other"
      iam_service_account_id    = "serviceaccount-test"
    }
  }

  expect_failures = [kubectl_manifest.secret_store]
}

run "reject_blank_workload_identity_name" {
  command = plan

  variables {
    workload_identity = {
      service_account_name   = " "
      iam_service_account_id = "serviceaccount-test"
    }
  }

  expect_failures = [var.workload_identity]
}

run "reject_malformed_iam_service_account_id" {
  command = plan

  variables {
    workload_identity = {
      service_account_name   = "secretstash-reader"
      iam_service_account_id = "serviceaccount-9"
    }
  }

  expect_failures = [var.workload_identity]
}
