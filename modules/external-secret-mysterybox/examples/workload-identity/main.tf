module "eso" {
  count  = local.settings.install_eso ? 1 : 0
  source = "../../../external-secrets-operator"

  namespace     = local.eso_namespace
  chart_version = "2.15.0"
  install_crds  = true
  values = [yamlencode({
    rbac           = { serviceAccountTokenCreate = false }
    serviceAccount = { name = local.eso_service_account_name }
  })]
}

module "app_secret" {
  source = "../.."

  namespace            = local.namespace
  create_namespace     = local.settings.create_namespace
  secret_store_name    = local.secret_store_name
  target_secret_name   = local.target_secret_name
  mysterybox_secret_id = local.settings.mysterybox_secret_id

  workload_identity = {
    service_account_name   = local.reader_service_account_name
    iam_service_account_id = nebius_iam_v1_federated_credentials.reader.subject_id
    token_request = {
      controller_namespace            = local.eso_namespace
      controller_service_account_name = local.eso_service_account_name
    }
  }

  # The store needs the served CRDs and a reader with payload access at first reconciliation.
  depends_on = [
    module.eso,
    nebius_iam_v1_group_membership.reader,
    nebius_iam_v1_access_permit.read,
  ]
}
