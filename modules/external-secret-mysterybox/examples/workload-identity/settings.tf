locals {
  settings = yamldecode(file("${path.module}/settings.yaml"))

  kubeconfig_path             = try(local.settings.kubeconfig_path, "~/.kube/config")
  namespace                   = try(local.settings.namespace, "my-app")
  reader_service_account_name = try(local.settings.reader_service_account_name, "secretstash-reader")
  secret_store_name           = try(local.settings.secret_store_name, "nebius-mysterybox")
  target_secret_name          = try(local.settings.target_secret_name, "my-app-secret")
  eso_namespace               = try(local.settings.eso_namespace, "external-secrets")
  eso_service_account_name    = try(local.settings.eso_service_account_name, "external-secrets")
}
