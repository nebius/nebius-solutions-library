locals {
  grafana_tunnel_enabled = var.grafana_tunnel.enabled && (var.enable_grafana || var.enable_prometheus)

  grafana_tunnel_service_definitions = concat(
    var.enable_grafana ? [{
      key    = "nebius"
      name   = "nebiusgrafana"
      target = "grafana-solution-by-nebius.o11y.svc.cluster.local:80"
      type   = "http"
    }] : [],
    var.enable_prometheus ? [{
      key    = "prometheus"
      name   = "prometheusgrafana"
      target = "grafana-and-prometheus.o11y.svc.cluster.local:80"
      type   = "http"
    }] : [],
  )

  grafana_tunnel_agent_services = [
    for service in local.grafana_tunnel_service_definitions : {
      name   = service.name
      target = service.target
      type   = service.type
    }
  ]

  grafana_tunnel_id_mask = local.grafana_tunnel_enabled ? substr(
    trimprefix(nebius_tunnel_v1_tunnel.grafana[0].id, "applicationtunnel-"),
    3,
    -1,
  ) : null

  grafana_tunnel_urls = local.grafana_tunnel_enabled ? {
    for service in local.grafana_tunnel_service_definitions :
    service.key => "https://${service.name}-${local.grafana_tunnel_id_mask}.tunnel.applications.${var.region}.nebius.cloud"
  } : {}
}

resource "nebius_tunnel_v1_tunnel" "grafana" {
  count = local.grafana_tunnel_enabled ? 1 : 0

  # The Tunnel API rejects metadata.name because tunnels are unnamed resources.
  parent_id   = var.parent_id
  title       = "${var.cluster_name} Grafana"
  description = "Public HTTPS endpoints for the Grafana installations in ${var.cluster_name}."
}

resource "nebius_iam_v1_service_account" "grafana_tunnel_agent" {
  count = local.grafana_tunnel_enabled ? 1 : 0

  parent_id   = var.parent_id
  name        = "${var.cluster_name}-grafana-tunnel-agent"
  description = "Authenticates the Nebius Tunnel agent for ${var.cluster_name} Grafana."
}

resource "nebius_iam_v1_group" "grafana_tunnel_agents" {
  count = local.grafana_tunnel_enabled ? 1 : 0

  parent_id = var.parent_id
  name      = "${var.cluster_name}-grafana-tunnel-agents"
}

resource "nebius_iam_v1_group_membership" "grafana_tunnel_agent" {
  count = local.grafana_tunnel_enabled ? 1 : 0

  parent_id = nebius_iam_v1_group.grafana_tunnel_agents[0].id
  member_id = nebius_iam_v1_service_account.grafana_tunnel_agent[0].id
}

resource "nebius_iam_v1_access_permit" "grafana_tunnel_agent" {
  count = local.grafana_tunnel_enabled ? 1 : 0

  parent_id   = nebius_iam_v1_group.grafana_tunnel_agents[0].id
  resource_id = nebius_tunnel_v1_tunnel.grafana[0].id
  role        = "applicationtunnel.agent"
}

resource "tls_private_key" "grafana_tunnel_agent" {
  count = local.grafana_tunnel_enabled ? 1 : 0

  algorithm = "RSA"
  rsa_bits  = 4096
}

resource "nebius_iam_v1_auth_public_key" "grafana_tunnel_agent" {
  count = local.grafana_tunnel_enabled ? 1 : 0

  parent_id   = var.parent_id
  name        = "${var.cluster_name}-grafana-tunnel-agent"
  description = "Terraform-managed authorized key for the Grafana tunnel agent."
  account = {
    service_account = {
      id = nebius_iam_v1_service_account.grafana_tunnel_agent[0].id
    }
  }
  data = tls_private_key.grafana_tunnel_agent[0].public_key_pem
}

resource "kubernetes_secret_v1" "grafana_tunnel_agent" {
  count = local.grafana_tunnel_enabled ? 1 : 0

  metadata {
    name      = "grafana-tunnel-agent-iam-key"
    namespace = "o11y"
  }

  data = {
    "private_key.pem" = tls_private_key.grafana_tunnel_agent[0].private_key_pem
  }

  type = "Opaque"

  depends_on = [module.o11y]
}

resource "helm_release" "grafana_tunnel_agent" {
  count = local.grafana_tunnel_enabled ? 1 : 0

  name             = "grafana-tunnel-agent"
  repository       = "oci://cr.eu-north1.nebius.cloud/marketplace/chart"
  chart            = "nebius-tunnel-agent"
  version          = var.grafana_tunnel.chart_version
  namespace        = "o11y"
  create_namespace = true
  atomic           = true
  wait             = true

  values = [
    yamlencode({
      config = {
        tunnel_id = nebius_tunnel_v1_tunnel.grafana[0].id
        iam = {
          service_account = {
            service_account_id = nebius_iam_v1_service_account.grafana_tunnel_agent[0].id
            public_key_id      = nebius_iam_v1_auth_public_key.grafana_tunnel_agent[0].id
            private_key_path   = "sa/private_key.pem"
          }
        }
        services = local.grafana_tunnel_agent_services
      }
      volumes = [{
        name = "iam-key"
        secret = {
          secretName = kubernetes_secret_v1.grafana_tunnel_agent[0].metadata[0].name
        }
      }]
      volumeMounts = [{
        name      = "iam-key"
        mountPath = "/etc/nebius-tunnel-agent/sa"
        readOnly  = true
      }]
      podAnnotations = {
        "tunnel.nebius.ai/iam-key-sha256" = nonsensitive(sha256(tls_private_key.grafana_tunnel_agent[0].private_key_pem))
      }
    })
  ]

  depends_on = [
    module.o11y,
    nebius_iam_v1_access_permit.grafana_tunnel_agent,
    nebius_iam_v1_group_membership.grafana_tunnel_agent,
  ]
}
