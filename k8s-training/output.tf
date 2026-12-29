
output "kube_cluster" {
  description = "Kubernetes cluster info."
  value = {
    id        = try(nebius_mk8s_v1_cluster.k8s-cluster.id, null)
    name      = try(nebius_mk8s_v1_cluster.k8s-cluster.name, null)
    endpoints = nebius_mk8s_v1_cluster.k8s-cluster.status.control_plane.endpoints
  }
}

output "grafana_password" {
  sensitive = true
  value     = module.o11y.nebius_grafana_password
}

output "prometheus_grafana_password" {
  description = "Bootstrap admin password for the Grafana bundled with Prometheus; null when Prometheus is disabled."
  sensitive   = true
  value       = module.o11y.prometheus_grafana_password
}

output "grafana_tunnel_urls" {
  description = "Public HTTPS Grafana URLs keyed by implementation; empty when Grafana tunneling is disabled or no Grafana implementation is enabled."
  value       = local.grafana_tunnel_enabled ? module.grafana_tunnel[0].urls : tomap({})
}

output "grafana_service_account" {
  description = "Grafana service account information."
  sensitive   = true
  value       = module.o11y.grafana_service_account
}
output "kube_cluster_ca_certificate" {
  sensitive = true
  value     = nebius_mk8s_v1_cluster.k8s-cluster.status.control_plane.auth.cluster_ca_certificate
}

output "shared-filesystem" {
  description = "Shared-filesystem."
  value       = local.shared-filesystem
}

output "filesystem_csi" {
  description = "Nebius Shared Filesystem CSI installation details."
  value = local.filesystem_csi_enabled ? {
    release_name                = nonsensitive(one(helm_release.filesystem_csi).name)
    namespace                   = nonsensitive(one(helm_release.filesystem_csi).namespace)
    status                      = nonsensitive(one(helm_release.filesystem_csi).status)
    storage_class_name          = local.filesystem_csi_storage_class_name
    default_storage_class_patch = var.filesystem_csi.make_default_storage_class
  } : null
}

output "gb300_racks" {
  description = "GB300 rack resources and the MK8s-managed IMEX mode. Empty when GB300 is disabled."
  value = {
    for rack, node_group in nebius_mk8s_v1_node_group.gb300 : rack => {
      node_group_id        = node_group.id
      nvlink_group_id      = nebius_compute_v1_nvl_instance_group.gb300[rack].id
      node_count           = local.gb300_racks[rack].node_count
      gpu_count            = local.gb300_racks[rack].node_count * local.gb300_gpus_per_node
      infiniband_fabric    = local.infiniband_fabric
      imex_management_mode = "mk8s-driverfull-static"
    }
  }
}

output "nat_gateway" {
  description = "NAT gateway public IP pool for allowlisting and prepared worker route-table ID for routing cutover; null when disabled."
  value       = one(module.nat-gateway)
}

output "runai_url" {
  description = "Run:ai control-plane or regional worker HTTPS endpoint."
  value       = one(module.runai[*].url)
}

output "runai_connection" {
  description = "Infrastructure coordinates for attaching an application to the fleet after Run:ai registration."
  value = var.enable_runai ? {
    schemaVersion = 1
    tenantId      = var.tenant_id
    projectId     = var.parent_id
    region        = var.region
    role          = local.runai_worker ? "worker" : "control-plane"
    clusterId     = local.runai_registered ? var.runai.cluster_uid : null
    runaiApiUrl   = local.runai_worker ? try(var.runai.control_plane_url, null) : one(module.runai[*].url)
    placementPools = [for index, pool in local.gpu_groups : {
      alias    = lookup(pool.labels, "runai.nebius/pool", "gpu-${index}")
      platform = pool.platform
      preset   = pool.preset
    }]
    registry = local.regional_registry == null ? null : {
      id  = local.regional_registry.id
      url = "${local.regional_registry.status.registry_fqdn}/${trimprefix(local.regional_registry.id, "registry-")}"
    }
    capabilities = {
      dynamo      = var.enable_dynamo
      nimOperator = var.enable_nim_operator
      serving     = try(var.runai.serving != null, false)
      audit       = var.mk8s_cluster_audit_logs
    }
  } : null
}
