variable "enable_observability" {
  description = "Deploy a read-only NAT metrics exporter. Requires an existing Prometheus scraper."
  type        = bool
  default     = false
}

resource "kubectl_manifest" "metrics_script" {
  count = var.enable_observability ? 1 : 0
  yaml_body = yamlencode({
    apiVersion = "v1"
    kind       = "ConfigMap"
    metadata   = { name = "nat-gateway-metrics", namespace = local.namespace }
    data       = { "metrics.py" = file("${path.module}/files/metrics.py") }
  })
  depends_on = [kubectl_manifest.namespace]
}

resource "kubectl_manifest" "metrics" {
  count = var.enable_observability ? 1 : 0
  yaml_body = yamlencode({
    apiVersion = "apps/v1"
    kind       = "DaemonSet"
    metadata   = { name = "nat-gateway-metrics", namespace = local.namespace }
    spec = {
      selector = { matchLabels = { app = "nat-gateway-metrics" } }
      template = {
        metadata = {
          labels = { app = "nat-gateway-metrics" }
          annotations = {
            "prometheus.io/scrape" = "true"
            "prometheus.io/port"   = "19101"
            "prometheus.io/path"   = "/metrics"
            "checksum/script"      = filesha256("${path.module}/files/metrics.py")
          }
        }
        spec = {
          nodeSelector                 = local.node_selector
          hostNetwork                  = true
          dnsPolicy                    = "ClusterFirstWithHostNet"
          automountServiceAccountToken = false
          tolerations                  = [{ key = local.node_taint.key, operator = "Equal", value = "true", effect = "NoSchedule" }]
          securityContext              = { runAsNonRoot = true, runAsUser = 65534, runAsGroup = 65534, seccompProfile = { type = "RuntimeDefault" } }
          containers = [{
            name    = "metrics"
            image   = "python:3.13.11-slim-bookworm"
            command = ["python3", "-B", "/app/metrics.py"]
            env     = [{ name = "HOST_IP", valueFrom = { fieldRef = { fieldPath = "status.hostIP" } } }]
            ports   = [{ name = "metrics", containerPort = 19101 }]
            resources = {
              requests = { cpu = "20m", memory = "32Mi" }
              limits   = { cpu = "100m", memory = "64Mi" }
            }
            securityContext = { allowPrivilegeEscalation = false, readOnlyRootFilesystem = true, capabilities = { drop = ["ALL"] } }
            readinessProbe  = { tcpSocket = { port = "metrics" }, initialDelaySeconds = 3, periodSeconds = 10 }
            livenessProbe   = { tcpSocket = { port = "metrics" }, initialDelaySeconds = 10, periodSeconds = 30 }
            volumeMounts = [
              { name = "script", mountPath = "/app", readOnly = true },
              { name = "health", mountPath = "/host/health", readOnly = true },
              { name = "netfilter", mountPath = "/host/netfilter", readOnly = true },
              { name = "net-dev", mountPath = "/host/net-dev", readOnly = true },
            ]
          }]
          volumes = [
            { name = "script", configMap = { name = "nat-gateway-metrics" } },
            { name = "health", hostPath = { path = "/run/nebius-nat-gateway", type = "Directory" } },
            { name = "netfilter", hostPath = { path = "/proc/sys/net/netfilter", type = "Directory" } },
            { name = "net-dev", hostPath = { path = "/proc/net/dev", type = "File" } },
          ]
        }
      }
    }
  })
  depends_on = [kubectl_manifest.metrics_script, nebius_mk8s_v1_node_group.gateway]
}
