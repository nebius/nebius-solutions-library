locals {
  external_secret_name = (
    var.external_secret_name != null && trimspace(var.external_secret_name) != ""
    ? trimspace(var.external_secret_name)
    : var.target_secret_name
  )

  workload_identity_namespace = (
    try(var.workload_identity.service_account_namespace, null) == null
    ? var.namespace
    : trimspace(var.workload_identity.service_account_namespace)
  )

  secret_store_auth = merge(
    var.workload_identity == null ? {
      serviceAccountCredsSecretRef = {
        name = var.service_account_credentials_secret_name != null ? trimspace(var.service_account_credentials_secret_name) : ""
        key  = var.service_account_credentials_secret_key != null ? trimspace(var.service_account_credentials_secret_key) : ""
      }
    } : {},
    var.workload_identity != null ? {
      workloadIdentity = {
        serviceAccountRef = merge(
          { name = trimspace(var.workload_identity.service_account_name) },
          var.secret_store_kind == "ClusterSecretStore" ? { namespace = local.workload_identity_namespace } : {}
        )
        iamServiceAccountID = trimspace(var.workload_identity.iam_service_account_id)
      }
    } : {}
  )

  secret_store_manifest = {
    apiVersion = "external-secrets.io/v1"
    kind       = var.secret_store_kind
    metadata = merge(
      {
        name = var.secret_store_name
      },
      var.secret_store_kind == "SecretStore" ? {
        namespace = var.namespace
      } : {}
    )
    spec = {
      provider = {
        nebiusmysterybox = merge(
          {
            apiDomain = var.api_domain
            auth      = local.secret_store_auth
          },
          var.ca_provider_secret_name != null && trimspace(var.ca_provider_secret_name) != "" ? {
            caProvider = {
              certSecretRef = {
                name = trimspace(var.ca_provider_secret_name)
                key  = trimspace(var.ca_provider_secret_key)
              }
            }
          } : {}
        )
      }
    }
  }

  external_secret_manifest = {
    apiVersion = "external-secrets.io/v1"
    kind       = "ExternalSecret"
    metadata = {
      name      = local.external_secret_name
      namespace = var.namespace
    }
    spec = merge(
      {
        refreshInterval = var.refresh_interval
        secretStoreRef = {
          kind = var.secret_store_kind
          name = var.secret_store_name
        }
        target = merge(
          {
            name           = var.target_secret_name
            creationPolicy = var.creation_policy
          },
          var.deletion_policy != null && trimspace(var.deletion_policy) != "" ? {
            deletionPolicy = var.deletion_policy
          } : {}
        )
      },
      var.mysterybox_secret_version != null && trimspace(var.mysterybox_secret_version) != "" ? {
        dataFrom = [{
          extract = {
            key     = var.mysterybox_secret_id
            version = var.mysterybox_secret_version
          }
        }]
        } : {
        dataFrom = [{
          extract = {
            key = var.mysterybox_secret_id
          }
        }]
      }
    )
  }
}

resource "kubernetes_namespace_v1" "this" {
  count = var.create_namespace ? 1 : 0

  metadata {
    name = var.namespace
  }
}

resource "kubectl_manifest" "secret_store" {
  count = var.create_secret_store ? 1 : 0

  yaml_body = yamlencode(local.secret_store_manifest)

  lifecycle {
    precondition {
      condition = var.workload_identity != null || (
        try(trimspace(var.service_account_credentials_secret_name) != "", false) &&
        try(trimspace(var.service_account_credentials_secret_key) != "", false)
      )
      error_message = "service_account_credentials_secret_name and service_account_credentials_secret_key must be set when creating a store without workload_identity."
    }

    precondition {
      condition = var.workload_identity == null || (
        var.service_account_credentials_secret_name == null && var.service_account_credentials_secret_key == null
      )
      error_message = "Set either workload_identity or the credentials Secret inputs when creating a store."
    }

    precondition {
      condition     = var.workload_identity == null || var.secret_store_kind == "ClusterSecretStore" || local.workload_identity_namespace == var.namespace
      error_message = "A SecretStore's workload identity service account must be in the same namespace as the store."
    }
  }

  depends_on = [
    kubernetes_namespace_v1.this,
    kubernetes_role_binding_v1.workload_identity,
  ]
}

resource "kubectl_manifest" "external_secret" {
  yaml_body = yamlencode(local.external_secret_manifest)

  depends_on = [
    kubernetes_namespace_v1.this,
    kubectl_manifest.secret_store,
  ]
}
