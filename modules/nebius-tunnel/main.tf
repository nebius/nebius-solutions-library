resource "nebius_tunnel_v1_tunnel" "this" {
  # The Tunnel API rejects metadata.name because tunnels are unnamed resources.
  parent_id   = var.parent_id
  title       = var.title
  description = var.description
}

resource "nebius_iam_v1_service_account" "agent" {
  parent_id   = var.parent_id
  name        = "${var.name}-agent"
  description = "Authenticates the Nebius Tunnel agent for ${var.title}."
}

resource "nebius_iam_v1_group" "agents" {
  parent_id = var.parent_id
  name      = "${var.name}-agents"
}

resource "nebius_iam_v1_group_membership" "agent" {
  parent_id = nebius_iam_v1_group.agents.id
  member_id = nebius_iam_v1_service_account.agent.id
}

resource "nebius_iam_v1_access_permit" "agent" {
  parent_id   = nebius_iam_v1_group.agents.id
  resource_id = nebius_tunnel_v1_tunnel.this.id
  role        = "applicationtunnel.agent"
}

resource "tls_private_key" "agent" {
  algorithm = "RSA"
  rsa_bits  = 4096
}

resource "nebius_iam_v1_auth_public_key" "agent" {
  parent_id   = var.parent_id
  name        = "${var.name}-agent"
  description = "Terraform-managed authorized key for the ${var.release_name}."
  account = {
    service_account = {
      id = nebius_iam_v1_service_account.agent.id
    }
  }
  data = tls_private_key.agent.public_key_pem
}

resource "kubernetes_secret_v1" "agent" {
  metadata {
    name      = "${var.release_name}-iam-key"
    namespace = var.namespace
  }

  data = {
    "private_key.pem" = tls_private_key.agent.private_key_pem
  }

  type = "Opaque"
}

resource "helm_release" "agent" {
  name             = var.release_name
  repository       = "oci://cr.eu-north1.nebius.cloud/marketplace/chart"
  chart            = "nebius-tunnel-agent"
  version          = var.chart_version
  namespace        = var.namespace
  create_namespace = true
  atomic           = true
  wait             = true

  values = [
    yamlencode({
      config = {
        tunnel_id = nebius_tunnel_v1_tunnel.this.id
        iam = {
          service_account = {
            service_account_id = nebius_iam_v1_service_account.agent.id
            public_key_id      = nebius_iam_v1_auth_public_key.agent.id
            private_key_path   = "sa/private_key.pem"
          }
        }
        services = [for service in var.services : merge(service, { type = "http" })]
      }
      volumes = [{
        name = "iam-key"
        secret = {
          secretName = kubernetes_secret_v1.agent.metadata[0].name
        }
      }]
      volumeMounts = [{
        name      = "iam-key"
        mountPath = "/etc/nebius-tunnel-agent/sa"
        readOnly  = true
      }]
      podAnnotations = {
        "tunnel.nebius.ai/iam-key-sha256" = nonsensitive(sha256(tls_private_key.agent.private_key_pem))
      }
    })
  ]

  depends_on = [
    nebius_iam_v1_access_permit.agent,
    nebius_iam_v1_group_membership.agent,
  ]
}
