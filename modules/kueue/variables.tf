variable "chart_version" {
  description = "Kueue Helm chart version."
  type        = string
  default     = "0.21.0"
  nullable    = false

  validation {
    condition = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", var.chart_version)) && try(
      tonumber(split(".", var.chart_version)[0]) > 0 || tonumber(split(".", var.chart_version)[1]) >= 21,
      false
    )
    error_message = "chart_version must be a release version of 0.21.0 or newer."
  }
}

variable "namespace" {
  description = "Kubernetes namespace for Kueue."
  type        = string
  default     = "kueue-system"
  nullable    = false

  validation {
    condition = (
      length(var.namespace) <= 63 &&
      can(regex("^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", var.namespace))
    )
    error_message = "namespace must be a valid Kubernetes namespace name."
  }
}

variable "topology_name" {
  description = "Name of the Topology to create and attach to GPU flavors. Use null for plain flavors."
  type        = string
  default     = null
}

variable "gpu_node_groups_by_flavor" {
  description = "GPU node group ID selected by each Kueue ResourceFlavor name."
  type        = map(string)
  default     = {}
}

variable "helm_values" {
  description = "Helm values documents applied in order to the Kueue chart."
  type        = list(string)
  default     = []
}
