locals {
  eso_chart_version        = local.f.secrets.external_secrets_chart_version
  eso_service_account_name = "external-secrets"
  workload_secrets = {
    for key, secret in local.f.secrets.workload_secrets : key => merge(secret, {
      store_name             = "serverless-${key}"
      iam_service_account_id = lookup(secret.federated_service_accounts, var.target, null)
    })
  }
}

module "external_secrets" {
  count         = length(local.f.secrets.workload_secrets) > 0 || local.eso_chart_version == "2.15.0" ? 1 : 0
  source        = "../../../modules/external-secrets-operator"
  chart_version = local.eso_chart_version

  values = local.eso_chart_version == "2.15.0" ? [yamlencode({
    rbac           = { serviceAccountTokenCreate = false }
    serviceAccount = { name = local.eso_service_account_name }
  })] : []
}

resource "nebius_iam_v1_federated_credentials" "workload_secret" {
  for_each = {
    for key, secret in local.workload_secrets : key => secret
    if secret.iam_service_account_id != null
  }

  parent_id            = local.cluster.project_id
  name                 = "eso-${var.target}-${substr(sha256("${local.f.name}/${each.key}"), 0, 16)}"
  subject_id           = each.value.iam_service_account_id
  federated_subject_id = "system:serviceaccount:${each.value.namespace}:${each.value.store_name}"

  oidc_provider = {
    issuer_url = "https://oidc.mk8s.api.nebius.cloud/${local.cluster.cluster_id}"
  }
}

module "workload_secret" {
  for_each = local.workload_secrets
  source   = "../../../modules/external-secret-mysterybox"

  namespace                 = each.value.namespace
  create_namespace          = each.value.create_namespace
  secret_store_name         = each.value.store_name
  target_secret_name        = each.value.name
  mysterybox_secret_id      = each.value.secret_id
  mysterybox_secret_version = each.value.version

  service_account_credentials_secret_name = each.value.iam_service_account_id == null ? local.f.secrets.mysterybox_credentials_secret : null
  service_account_credentials_secret_key  = each.value.iam_service_account_id == null ? "subject-credentials.json" : null
  workload_identity = each.value.iam_service_account_id == null ? null : {
    service_account_name   = each.value.store_name
    iam_service_account_id = nebius_iam_v1_federated_credentials.workload_secret[each.key].subject_id
    token_request = {
      controller_namespace            = module.external_secrets[0].namespace
      controller_service_account_name = local.eso_service_account_name
    }
  }

  # The target namespace can be owned by the platform or the tenant chart.
  depends_on = [module.external_secrets, kubernetes_namespace_v1.ns, helm_release.tenant]
}
