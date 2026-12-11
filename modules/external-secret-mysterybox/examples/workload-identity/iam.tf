data "nebius_mk8s_v1_cluster" "existing" {
  id = local.settings.cluster_id
}

locals {
  project_id      = data.nebius_mk8s_v1_cluster.existing.parent_id
  reader_identity = "${local.settings.cluster_id}/${local.namespace}/${local.reader_service_account_name}"
  iam_name        = "eso-${substr(local.reader_service_account_name, 0, 20)}-${substr(sha256(local.reader_identity), 0, 12)}"
  group_parent_id = try(local.settings.iam_group_parent_id, local.project_id)
  permit_targets  = toset(try(local.settings.iam_permit_targets, [local.settings.mysterybox_secret_id]))
}

resource "nebius_iam_v1_service_account" "reader" {
  parent_id = local.project_id
  name      = "${local.iam_name}-reader"
}

resource "nebius_iam_v1_group" "readers" {
  parent_id = local.group_parent_id
  name      = "${local.iam_name}-readers"
}

resource "nebius_iam_v1_group_membership" "reader" {
  parent_id = nebius_iam_v1_group.readers.id
  member_id = nebius_iam_v1_service_account.reader.id
}

resource "nebius_iam_v1_access_permit" "read" {
  for_each = local.permit_targets

  parent_id   = nebius_iam_v1_group.readers.id
  resource_id = each.key
  role        = "secretstash.payload-viewer"
}

resource "nebius_iam_v1_federated_credentials" "reader" {
  parent_id            = local.project_id
  name                 = "${local.iam_name}-reader"
  subject_id           = nebius_iam_v1_service_account.reader.id
  federated_subject_id = "system:serviceaccount:${local.namespace}:${local.reader_service_account_name}"

  oidc_provider = {
    issuer_url = "https://oidc.mk8s.api.nebius.cloud/${local.settings.cluster_id}"
  }
}
