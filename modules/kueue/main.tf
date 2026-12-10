# Atomic installs and upgrades wait for readiness. Uninstall can time out
# waiting for an aggregate ClusterRole that Kubernetes recreates.
resource "helm_release" "this" {
  name             = "kueue"
  repository       = "oci://registry.k8s.io/kueue/charts"
  chart            = "kueue"
  version          = var.chart_version
  namespace        = var.namespace
  create_namespace = true
  atomic           = true
  wait             = false
  values           = concat([file("${path.module}/values.yaml")], var.helm_values)
}

# During teardown, wait = true on ResourceFlavor and Topology makes Terraform
# wait for both to be deleted. Otherwise Helm can remove the Kueue controller
# before it clears their finalizers, leaving the uninstall stuck.
resource "kubectl_manifest" "topology" {
  count = var.topology_name == null ? 0 : 1
  wait  = true

  yaml_body = yamlencode({
    apiVersion = "kueue.x-k8s.io/v1beta2"
    kind       = "Topology"
    metadata = {
      name = var.topology_name
    }
    spec = {
      levels = [
        { nodeLabel = "topology.nebius.com/gpu-cluster-id" },
        { nodeLabel = "topology.nebius.com/tier-2" },
        { nodeLabel = "topology.nebius.com/tier-1" },
        { nodeLabel = "kubernetes.io/hostname" },
      ]
    }
  })

  depends_on = [helm_release.this]
}

resource "kubectl_manifest" "resource_flavor" {
  for_each = var.gpu_node_groups_by_flavor
  wait     = true

  yaml_body = yamlencode({
    apiVersion = "kueue.x-k8s.io/v1beta2"
    kind       = "ResourceFlavor"
    metadata = {
      name = each.key
    }
    spec = merge(
      {
        nodeLabels = { "nebius.com/node-group-id" = each.value }
        tolerations = [{
          key      = "nvidia.com/gpu"
          operator = "Exists"
          effect   = "NoSchedule"
        }]
      },
      var.topology_name == null ? {} : { topologyName = var.topology_name },
    )
  })

  depends_on = [helm_release.this, kubectl_manifest.topology]
}
