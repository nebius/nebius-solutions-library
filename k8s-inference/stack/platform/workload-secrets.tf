locals {
  eso_chart_version        = local.f.secrets.external_secrets_chart_version
  eso_service_account_name = "external-secrets"
  federated_workload_secrets = {
    for name, secret in local.f.secrets.workload_secrets : name => secret
    if contains(keys(secret.federated_service_accounts), var.target)
  }
}

module "external_secrets" {
  count         = length(local.f.secrets.workload_secrets) > 0 || local.eso_chart_version == "2.10.0" ? 1 : 0
  source        = "../../../modules/external-secrets-operator"
  chart_version = local.eso_chart_version

  values = local.eso_chart_version == "2.10.0" ? [yamlencode({
    rbac           = { serviceAccountTokenCreate = false }
    serviceAccount = { name = local.eso_service_account_name }
  })] : []
}

resource "nebius_iam_v1_federated_credentials" "workload_secret" {
  for_each = local.federated_workload_secrets

  parent_id            = local.cluster.project_id
  name                 = "eso-${var.target}-${substr(sha256("${local.f.name}/${each.key}"), 0, 16)}"
  subject_id           = each.value.federated_service_accounts[var.target]
  federated_subject_id = "system:serviceaccount:${each.value.namespace}:serverless-${each.key}"

  oidc_provider = {
    issuer_url = "https://oidc.mk8s.api.nebius.cloud/${local.cluster.cluster_id}"
  }
}

module "workload_secret" {
  for_each = local.f.secrets.workload_secrets
  source   = "../../../modules/external-secret-mysterybox"

  namespace                 = each.value.namespace
  create_namespace          = each.value.create_namespace
  secret_store_name         = "serverless-${each.key}"
  target_secret_name        = each.value.name
  mysterybox_secret_id      = each.value.secret_id
  mysterybox_secret_version = each.value.version

  service_account_credentials_secret_name = contains(keys(local.federated_workload_secrets), each.key) ? null : local.f.secrets.mysterybox_credentials_secret
  service_account_credentials_secret_key  = contains(keys(local.federated_workload_secrets), each.key) ? null : "subject-credentials.json"
  workload_identity = contains(keys(local.federated_workload_secrets), each.key) ? {
    service_account_name   = "serverless-${each.key}"
    iam_service_account_id = nebius_iam_v1_federated_credentials.workload_secret[each.key].subject_id
    token_request = {
      controller_namespace            = module.external_secrets[0].namespace
      controller_service_account_name = local.eso_service_account_name
    }
  } : null

  depends_on = [module.external_secrets, kubernetes_namespace_v1.ns, helm_release.tenant]
}
