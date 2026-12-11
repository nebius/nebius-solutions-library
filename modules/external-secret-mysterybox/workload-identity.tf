locals {
  managed_workload_identity = var.create_secret_store && try(var.workload_identity.token_request, null) != null ? { this = var.workload_identity } : {}
}

resource "kubernetes_service_account_v1" "workload_identity" {
  for_each = local.managed_workload_identity

  metadata {
    name      = trimspace(each.value.service_account_name)
    namespace = local.workload_identity_namespace
  }

  automount_service_account_token = false
  depends_on                      = [kubernetes_namespace_v1.this]
}

resource "kubernetes_role_v1" "workload_identity" {
  for_each = kubernetes_service_account_v1.workload_identity

  metadata {
    name      = each.value.metadata[0].name
    namespace = each.value.metadata[0].namespace
  }

  rule {
    api_groups     = [""]
    resources      = ["serviceaccounts/token"]
    resource_names = [each.value.metadata[0].name]
    verbs          = ["create"]
  }
}

resource "kubernetes_role_binding_v1" "workload_identity" {
  for_each = kubernetes_role_v1.workload_identity

  metadata {
    name      = each.value.metadata[0].name
    namespace = each.value.metadata[0].namespace
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "Role"
    name      = each.value.metadata[0].name
  }

  subject {
    kind      = "ServiceAccount"
    name      = trimspace(local.managed_workload_identity[each.key].token_request.controller_service_account_name)
    namespace = trimspace(local.managed_workload_identity[each.key].token_request.controller_namespace)
  }
}
