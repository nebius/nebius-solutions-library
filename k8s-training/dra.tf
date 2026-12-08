locals {
  gb300_dra_enabled = local.gb300_enabled && var.gb300.dra
}

# MK8s manages DRANet. This release supplies NVIDIA GPU DRA and ComputeDomains.
resource "helm_release" "nvidia_dra" {
  count = local.gb300_dra_enabled ? 1 : 0

  name             = "dra-driver-nvidia-gpu"
  repository       = "https://helm.ngc.nvidia.com/nvidia"
  chart            = "dra-driver-nvidia-gpu"
  version          = "0.4.1"
  namespace        = "nvidia-dra-driver-gpu"
  create_namespace = true
  wait             = true
  timeout          = 900

  values = [yamlencode({
    nvidiaDriverRoot            = "/"
    gpuResourcesEnabledOverride = true
    resourceApiVersion          = "resource.k8s.io/v1"

    resources = {
      gpus           = { enabled = true }
      computeDomains = { enabled = true }
    }

    kubeletPlugin = {
      nodeSelector = {
        "nvidia.com/dra-kubelet-plugin" = "true"
      }
      # Explicit GB300 selection replaces the chart's discovery-label affinity.
      affinity = null
    }
  })]

  depends_on = [
    nebius_mk8s_v1_node_group.gb300,
    module.network-operator,
  ]
}

resource "helm_release" "nvidia_dra_driver" {
  count = var.gpu_dra.enabled ? 1 : 0

  name             = "dra-driver-nvidia-gpu"
  repository       = var.gpu_dra.chart_repository
  chart            = "dra-driver-nvidia-gpu"
  version          = var.gpu_dra.chart_version
  namespace        = var.gpu_dra.namespace
  create_namespace = true
  atomic           = true
  cleanup_on_fail  = true
  wait             = true
  timeout          = 600

  values = [yamlencode({
    nvidiaDriverRoot            = "/run/nvidia/driver"
    gpuResourcesEnabledOverride = true
    resources = {
      gpus = {
        enabled = true
      }
      computeDomains = {
        enabled = false
      }
    }
    featureGates = {
      # MIG Manager owns the static geometry. Enabling DynamicMIG here would
      # create a second owner that may tear down those MIG devices.
      DynamicMIG = false
    }
    kubeletPlugin = {
      nodeSelector = merge(
        {
          "nvidia.com/dra-kubelet-plugin" = "true"
        },
        local.managed_mig_dra_enabled ? {
          # Do not enumerate GPUs while MIG Manager is still converging. This
          # applies to both partitioned profiles and all-disabled transitions.
          # MIG Manager removes/changes this state during reconfiguration, which
          # also makes the DaemonSet recycle its per-node plugin pod.
          "nvidia.com/mig.config.state" = "success"
        } : {},
      )
    }
  })]

  depends_on = [
    kubernetes_job_v1.mig_config_reconciler,
    module.gpu-operator,
    nebius_mk8s_v1_node_group.gpu,
  ]
}
