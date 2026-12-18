variable "parent_id" {
  description = "Nebius project that owns the tunnel and its IAM resources."
  type        = string
}

variable "region" {
  description = "Region of the Nebius project, used in the generated endpoint hostnames."
  type        = string
}

variable "name" {
  description = "Name prefix for IAM resources. Use a distinct prefix per tunnel in a project."
  type        = string
}

variable "title" {
  description = "Display title for the tunnel."
  type        = string
}

variable "description" {
  description = "Optional description for the tunnel."
  type        = string
  default     = null
}

variable "namespace" {
  description = "Existing Kubernetes namespace for the agent and its Secret."
  type        = string
}

variable "release_name" {
  description = "Name of the tunnel agent Helm release, also used to name its Secret."
  type        = string
  default     = "nebius-tunnel-agent"
}

variable "chart_version" {
  description = "Version of the Nebius Tunnel agent Helm chart."
  type        = string
  default     = "1.2.0"
}

variable "services" {
  description = "HTTP routes keyed by output alias. Each name identifies a public endpoint and each target is a host:port reachable from the agent."
  type        = map(object({ name = string, target = string }))
  nullable    = false

  validation {
    condition     = alltrue([for service in var.services : can(regex("^[a-z0-9]{1,20}$", service.name))])
    error_message = "Each tunnel service name must contain 1 to 20 lowercase letters or digits."
  }

  validation {
    condition = length(var.services) > 0 && length(distinct([
      for service in var.services : service.name
    ])) == length(var.services)
    error_message = "Specify at least one service and give each service a distinct endpoint name."
  }
}
