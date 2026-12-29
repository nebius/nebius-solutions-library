locals {
  tunnel_id_mask = substr(trimprefix(nebius_tunnel_v1_tunnel.this.id, "applicationtunnel-"), 3, -1)
}

output "urls" {
  description = "Public HTTPS endpoints keyed by the aliases supplied in services."
  value = tomap({
    for key, service in var.services :
    key => "https://${service.name}-${local.tunnel_id_mask}.tunnel.applications.${var.region}.nebius.cloud"
  })
}
