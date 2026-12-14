mock_provider "kubernetes" {}
mock_provider "kubectl" {}

variables {
  namespace            = "app"
  secret_store_name    = "secretstash"
  target_secret_name   = "app-credentials"
  mysterybox_secret_id = "mbsec-test"
}

run "namespaced_store_omits_matching_reference_namespaces" {
  command = plan

  variables {
    service_account_credentials_secret_name      = "nebius-credentials"
    service_account_credentials_secret_key       = "subject-credentials.json"
    service_account_credentials_secret_namespace = "app"
    ca_provider_secret_name                      = "custom-ca"
    ca_provider_secret_namespace                 = "app"
  }

  assert {
    condition = (
      yamldecode(kubectl_manifest.secret_store[0].yaml_body).spec.provider.nebiusmysterybox.auth.serviceAccountCredsSecretRef == {
        name = "nebius-credentials"
        key  = "subject-credentials.json"
      } &&
      yamldecode(kubectl_manifest.secret_store[0].yaml_body).spec.provider.nebiusmysterybox.caProvider.certSecretRef == {
        name = "custom-ca"
        key  = "ca.crt"
      }
    )
    error_message = "A namespaced store must omit namespace from both Secret selectors, even when it is explicitly supplied."
  }
}

run "cluster_store_uses_distinct_credentials_and_ca_namespaces" {
  command = plan

  variables {
    secret_store_kind                            = "ClusterSecretStore"
    service_account_credentials_secret_name      = "nebius-credentials"
    service_account_credentials_secret_key       = "subject-credentials.json"
    service_account_credentials_secret_namespace = "credentials"
    ca_provider_secret_name                      = "custom-ca"
    ca_provider_secret_namespace                 = "certificates"
  }

  assert {
    condition = (
      yamldecode(kubectl_manifest.secret_store[0].yaml_body).spec.provider.nebiusmysterybox.auth.serviceAccountCredsSecretRef == {
        name      = "nebius-credentials"
        key       = "subject-credentials.json"
        namespace = "credentials"
      } &&
      yamldecode(kubectl_manifest.secret_store[0].yaml_body).spec.provider.nebiusmysterybox.caProvider.certSecretRef == {
        name      = "custom-ca"
        key       = "ca.crt"
        namespace = "certificates"
      }
    )
    error_message = "A cluster-wide store must render each Secret selector with its own namespace."
  }

  assert {
    condition = (
      yamldecode(kubectl_manifest.external_secret.yaml_body).metadata.namespace == "app" &&
      yamldecode(kubectl_manifest.external_secret.yaml_body).spec.secretStoreRef == {
        kind = "ClusterSecretStore"
        name = "secretstash"
      } &&
      yamldecode(kubectl_manifest.external_secret.yaml_body).spec.target.name == "app-credentials"
    )
    error_message = "The selector namespaces must not change the store reference or the target Secret's namespace or name."
  }
}

run "cluster_store_federation_uses_separate_reader_and_ca_namespaces" {
  command = plan

  variables {
    secret_store_kind            = "ClusterSecretStore"
    ca_provider_secret_name      = "custom-ca"
    ca_provider_secret_namespace = "certificates"
    workload_identity = {
      service_account_name      = "secretstash-reader"
      service_account_namespace = "identity"
      iam_service_account_id    = "serviceaccount-test"
    }
  }

  assert {
    condition = (
      yamldecode(kubectl_manifest.secret_store[0].yaml_body).spec.provider.nebiusmysterybox.auth == {
        workloadIdentity = {
          serviceAccountRef   = { name = "secretstash-reader", namespace = "identity" }
          iamServiceAccountID = "serviceaccount-test"
        }
      } &&
      yamldecode(kubectl_manifest.secret_store[0].yaml_body).spec.provider.nebiusmysterybox.caProvider.certSecretRef == {
        name      = "custom-ca"
        key       = "ca.crt"
        namespace = "certificates"
      }
    )
    error_message = "Federation and custom CA selectors must use their respective namespaces without adding credentials authentication."
  }
}

run "reject_cross_namespace_credentials_in_namespaced_store" {
  command = plan

  variables {
    service_account_credentials_secret_name      = "nebius-credentials"
    service_account_credentials_secret_key       = "subject-credentials.json"
    service_account_credentials_secret_namespace = "other"
  }

  expect_failures = [var.service_account_credentials_secret_namespace]
}

run "reject_cross_namespace_ca_in_namespaced_store" {
  command = plan

  variables {
    service_account_credentials_secret_name = "nebius-credentials"
    service_account_credentials_secret_key  = "subject-credentials.json"
    ca_provider_secret_name                 = "custom-ca"
    ca_provider_secret_namespace            = "other"
  }

  expect_failures = [var.ca_provider_secret_namespace]
}

run "reject_cluster_store_credentials_without_namespace" {
  command = plan

  variables {
    secret_store_kind                       = "ClusterSecretStore"
    service_account_credentials_secret_name = "nebius-credentials"
    service_account_credentials_secret_key  = "subject-credentials.json"
  }

  expect_failures = [var.service_account_credentials_secret_namespace]
}

run "reject_cluster_store_ca_without_namespace" {
  command = plan

  variables {
    secret_store_kind                            = "ClusterSecretStore"
    service_account_credentials_secret_name      = "nebius-credentials"
    service_account_credentials_secret_key       = "subject-credentials.json"
    service_account_credentials_secret_namespace = "credentials"
    ca_provider_secret_name                      = "custom-ca"
  }

  expect_failures = [var.ca_provider_secret_namespace]
}

run "reject_blank_reference_namespaces" {
  command = plan

  variables {
    service_account_credentials_secret_name      = "nebius-credentials"
    service_account_credentials_secret_key       = "subject-credentials.json"
    service_account_credentials_secret_namespace = " "
    ca_provider_secret_name                      = "custom-ca"
    ca_provider_secret_namespace                 = " "
  }

  expect_failures = [var.service_account_credentials_secret_namespace, var.ca_provider_secret_namespace]
}

run "reject_credentials_namespace_with_federation" {
  command = plan

  variables {
    service_account_credentials_secret_namespace = "app"
    workload_identity = {
      service_account_name   = "secretstash-reader"
      iam_service_account_id = "serviceaccount-test"
    }
  }

  expect_failures = [var.service_account_credentials_secret_namespace]
}

run "reject_ca_namespace_without_a_ca_secret" {
  command = plan

  variables {
    service_account_credentials_secret_name = "nebius-credentials"
    service_account_credentials_secret_key  = "subject-credentials.json"
    ca_provider_secret_namespace            = "app"
  }

  expect_failures = [var.ca_provider_secret_namespace]
}

run "reject_null_key_for_configured_ca" {
  command = plan

  variables {
    service_account_credentials_secret_name = "credentials"
    service_account_credentials_secret_key  = "subject-credentials.json"
    ca_provider_secret_name                 = "custom-ca"
    ca_provider_secret_key                  = null
  }

  expect_failures = [var.ca_provider_secret_key]
}

run "reject_blank_key_for_configured_ca" {
  command = plan

  variables {
    service_account_credentials_secret_name = "credentials"
    service_account_credentials_secret_key  = "subject-credentials.json"
    ca_provider_secret_name                 = "custom-ca"
    ca_provider_secret_key                  = "   "
  }

  expect_failures = [var.ca_provider_secret_key]
}

run "reject_reference_namespaces_for_existing_store" {
  command = plan

  variables {
    create_secret_store                          = false
    secret_store_kind                            = "ClusterSecretStore"
    service_account_credentials_secret_name      = "nebius-credentials"
    service_account_credentials_secret_key       = "subject-credentials.json"
    service_account_credentials_secret_namespace = "credentials"
    ca_provider_secret_name                      = "custom-ca"
    ca_provider_secret_namespace                 = "certificates"
  }

  expect_failures = [var.service_account_credentials_secret_namespace, var.ca_provider_secret_namespace]
}
