module "eso" {
  count  = local.settings.install_eso ? 1 : 0
  source = "../../../external-secrets-operator"
}

module "app_secret" {
  source = "../.."

  namespace                               = local.settings.namespace
  mysterybox_secret_id                    = local.settings.mysterybox_secret_id
  secret_store_name                       = local.settings.secret_store_name
  target_secret_name                      = local.settings.target_secret_name
  service_account_credentials_secret_name = local.settings.service_account_credentials_secret_name
  service_account_credentials_secret_key  = local.settings.service_account_credentials_secret_key

  # On a new installation the store requires the CRDs installed by ESO.
  depends_on = [module.eso]
}
