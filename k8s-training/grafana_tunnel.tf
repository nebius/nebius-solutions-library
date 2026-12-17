locals {
  grafana_tunnel_enabled = var.grafana_tunnel.enabled && (var.enable_grafana || var.enable_prometheus)
  grafana_tunnel_services = merge(
    var.enable_grafana ? {
      nebius = {
        name   = "nebiusgrafana"
        target = "grafana-solution-by-nebius.o11y.svc.cluster.local:80"
      }
    } : {},
    var.enable_prometheus ? {
      prometheus = {
        name   = "prometheusgrafana"
        target = "grafana-and-prometheus.o11y.svc.cluster.local:80"
      }
    } : {},
  )
}

module "grafana_tunnel" {
  source = "../modules/nebius-tunnel"
  count  = local.grafana_tunnel_enabled ? 1 : 0

  parent_id     = var.parent_id
  region        = var.region
  name          = "${var.cluster_name}-grafana-tunnel"
  title         = "${var.cluster_name} Grafana"
  description   = "Public HTTPS endpoints for the Grafana installations in ${var.cluster_name}."
  release_name  = "grafana-tunnel-agent"
  namespace     = "o11y"
  chart_version = var.grafana_tunnel.chart_version
  services      = local.grafana_tunnel_services

  depends_on = [
    module.o11y,
    nebius_mk8s_v1_node_group.cpu-only,
    nebius_mk8s_v1_node_group.gpu,
    nebius_mk8s_v1_node_group.gb300,
  ]
}
