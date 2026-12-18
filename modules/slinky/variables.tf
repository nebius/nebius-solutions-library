variable "config" {
  description = "One Slurm cluster in an existing Run:ai project namespace on this worker."
  type = object({
    project_namespace = string
    node_selector     = map(string)
    gpus_per_worker   = optional(number, 1)
    workers           = optional(number, 1)
    autoscaling = optional(object({
      prometheus_url         = string
      max_workers            = number
      service_monitor_labels = optional(map(string), {})
    }))
  })
  nullable = false

  validation {
    condition = (
      can(regex("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", var.config.project_namespace)) &&
      !contains(["default", "kube-system", "slinky", "runai", "runai-backend"], var.config.project_namespace) &&
      length(var.config.node_selector) > 0 &&
      alltrue([for key, value in var.config.node_selector : try(trimspace(key) != "" && trimspace(value) != "", false)]) &&
      alltrue([for n in [var.config.workers, var.config.gpus_per_worker] : n >= 0 && floor(n) == n])
    )
    error_message = "Supply a Run:ai project namespace, a nonempty worker selector and whole nonnegative worker and GPU counts."
  }
  validation {
    condition = var.config.autoscaling == null ? true : (
      can(regex("^https?://[a-zA-Z0-9.-]+(:[0-9]+)?/?$", var.config.autoscaling.prometheus_url)) &&
      var.config.autoscaling.max_workers > var.config.workers &&
      floor(var.config.autoscaling.max_workers) == var.config.autoscaling.max_workers
    )
    error_message = "Autoscaling needs a cluster-local Prometheus origin and a whole max_workers above the guaranteed worker count."
  }
}
