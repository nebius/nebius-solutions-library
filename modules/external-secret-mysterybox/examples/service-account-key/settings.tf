locals {
  settings = merge({
    kubeconfig_path                         = "~/.kube/config"
    namespace                               = "my-app"
    secret_store_name                       = "nebius-mysterybox"
    target_secret_name                      = "my-app-secret"
    service_account_credentials_secret_name = "nebius-mysterybox-sa-credentials"
    service_account_credentials_secret_key  = "subject-credentials.json"
  }, yamldecode(file("${path.module}/settings.yaml")))
}
