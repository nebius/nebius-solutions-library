terraform {
  required_version = ">= 1.11.0"
  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.0"
    }
  }
}

locals {
  repository = "oci://ghcr.io/slinkyproject/charts"
  version    = "1.3.0"
  namespace  = var.config.project_namespace
  scaling    = var.config.autoscaling
  gpu        = var.config.gpus_per_worker > 0
  # The stock chart uses alpine:latest for its log sidecars.
  logfile = { image = { digest = "sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e" } }

  # Each busy worker counts once. Also provision the largest minimum node request
  # from pending, unheld jobs, including a single multi-node job.
  selector = "namespace=\"${local.namespace}\",service=\"slurm-controller\",partition=\"all\""
  demand = join(" + ", [for metric in [
    "nodes_alloc", "nodes_mixed", "nodes_cg", "jobs_min_job_nodes_nohold"
  ] : "max(slurm_partition_${metric}{${local.selector}})"])

  scaled_object = {
    apiVersion = "keda.sh/v1alpha1"
    kind       = "ScaledObject"
    metadata   = { name = "slurm-worker-compute", namespace = local.namespace }
    spec = {
      scaleTargetRef  = { apiVersion = "slinky.slurm.net/v1beta1", kind = "NodeSet", name = "slurm-worker-compute" }
      minReplicaCount = var.config.workers
      maxReplicaCount = try(local.scaling.max_workers, null)
      pollingInterval = 15
      cooldownPeriod  = 90
      advanced = {
        horizontalPodAutoscalerConfig = { behavior = { scaleDown = { stabilizationWindowSeconds = 90 } } }
      }
      triggers = [{
        type       = "prometheus"
        metricType = "AverageValue"
        metadata = {
          serverAddress    = try(local.scaling.prometheus_url, null)
          query            = local.demand
          threshold        = "1"
          ignoreNullValues = "false"
        }
      }]
    }
  }
}

resource "helm_release" "crds" {
  name             = "slurm-operator-crds"
  namespace        = "slinky"
  create_namespace = true
  repository       = local.repository
  chart            = "slurm-operator-crds"
  version          = local.version
  atomic           = true
}

resource "helm_release" "operator" {
  name       = "slurm-operator"
  namespace  = helm_release.crds.namespace
  repository = local.repository
  chart      = "slurm-operator"
  version    = local.version
  atomic     = true
  wait       = true
  values = [yamlencode({
    certManager = { enabled = false }
    operator    = { namespaces = local.namespace, image = { digest = "sha256:eb2bf49e4760da7b5828de7db7ff3e4eb9ff79c34b9fd1e678c44fa328f4cdec" } }
    webhook     = { namespaces = local.namespace, image = { digest = "sha256:a41c72394ebcb6f8a43aab33d5d1d1dc42bc8af905f505a4b659d26cdac7cf10" } }
  })]
}

resource "helm_release" "slurm" {
  name       = "slurm"
  namespace  = local.namespace
  repository = local.repository
  chart      = "slurm"
  version    = local.version
  atomic     = true
  depends_on = [helm_release.operator]
  values = [yamlencode({
    configFiles = local.gpu ? { "gres.conf" = "AutoDetect=nvidia" } : {}
    controller = {
      slurmctld = { image = { digest = "sha256:733ec37eff951401021174a48a4cb9c20620144daa40135a75518fccd9ba7f19" } }
      logfile   = local.logfile
      extraConf = local.gpu ? "GresTypes=gpu" : null
      metrics = {
        enabled = local.scaling != null
        serviceMonitor = {
          enabled       = local.scaling != null
          interval      = "15s"
          scrapeTimeout = "10s"
          labels        = try(local.scaling.service_monitor_labels, {})
        }
      }
    }
    restapi    = { slurmrestd = { image = { digest = "sha256:41d6ceab8dc3470b71b291e09063f35083642154a37f2a2488d4bebb31131a75" } } }
    partitions = { all = { enabled = true } }
    nodesets = {
      compute = {
        replicas                     = var.config.workers
        extraConf                    = local.gpu ? "Gres=gpu:${var.config.gpus_per_worker}" : null
        workloadDisruptionProtection = true
        metadata = { labels = {
          "priorityClassName"            = "low"
          "kai.scheduler/preemptibility" = "non-preemptible"
        } }
        podSpec = { nodeSelector = var.config.node_selector }
        logfile = local.logfile
        slurmd = {
          image     = { digest = "sha256:9895a49dcd321cb17d68647a41fba9f8d2d22471742b78195386e6b4cc62b222" }
          resources = local.gpu ? { limits = { "nvidia.com/gpu" = var.config.gpus_per_worker } } : {}
        }
      }
    }
    extraObjects = local.scaling == null ? [] : [local.scaled_object]
  })]
}
