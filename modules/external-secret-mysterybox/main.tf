locals {
  external_secret_name = (
    var.external_secret_name != null && trimspace(var.external_secret_name) != ""
    ? trimspace(var.external_secret_name)
    : var.target_secret_name
  )

  workload_identity_namespace = try(trimspace(var.workload_identity.service_account_namespace), var.namespace)
  credentials_secret_name     = try(trimspace(var.service_account_credentials_secret_name), "")
  credentials_secret_key      = try(trimspace(var.service_account_credentials_secret_key), "")
  ca_secret_name              = try(trimspace(var.ca_provider_secret_name), "")

  is_cluster_store        = var.secret_store_kind == "ClusterSecretStore"
  uses_credentials_secret = var.create_secret_store && var.workload_identity == null
  uses_ca_secret          = var.create_secret_store && local.ca_secret_name != ""
  cluster_store_conditions = var.cluster_store_allowed_namespaces == null ? {} : {
    conditions = [{ namespaces = sort(tolist(var.cluster_store_allowed_namespaces)) }]
  }

  secret_store_auth = merge(
    var.workload_identity == null ? {
      serviceAccountCredsSecretRef = merge(
        { name = local.credentials_secret_name, key = local.credentials_secret_key },
        local.is_cluster_store ? { namespace = var.service_account_credentials_secret_namespace } : {}
      )
    } : {},
    var.workload_identity != null ? {
      workloadIdentity = {
        serviceAccountRef = merge(
          { name = trimspace(var.workload_identity.service_account_name) },
          local.is_cluster_store ? { namespace = local.workload_identity_namespace } : {}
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
      local.is_cluster_store ? {} : {
        namespace = var.namespace
      }
    )
    spec = merge(local.cluster_store_conditions, {
      provider = {
        nebiusmysterybox = merge(
          {
            apiDomain = var.api_domain
            auth      = local.secret_store_auth
          },
          local.uses_ca_secret ? {
            caProvider = {
              certSecretRef = merge(
                { name = local.ca_secret_name, key = try(trimspace(var.ca_provider_secret_key), "") },
                local.is_cluster_store ? { namespace = var.ca_provider_secret_namespace } : {}
              )
            }
          } : {}
        )
      }
    })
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
        local.credentials_secret_name != "" && local.credentials_secret_key != ""
      )
      error_message = "service_account_credentials_secret_name and service_account_credentials_secret_key must be set when creating a store without workload_identity."
    }

    precondition {
      condition = var.workload_identity == null || (
        local.credentials_secret_name == "" && local.credentials_secret_key == ""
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
