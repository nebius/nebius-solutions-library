variable "regional_registry" {
  description = "Create a registry by name or reference an existing registry in this project. An optional publisher group receives access to this registry only."
  type = object({
    name               = optional(string)
    existing_id        = optional(string)
    publisher_group_id = optional(string)
  })
  default = null

  validation {
    condition     = var.regional_registry == null ? true : (var.regional_registry.name != null) != (var.regional_registry.existing_id != null)
    error_message = "Set exactly one of regional_registry.name and regional_registry.existing_id."
  }
}

resource "nebius_registry_v1_registry" "regional" {
  count     = try(var.regional_registry.name != null, false) ? 1 : 0
  parent_id = var.parent_id
  name      = var.regional_registry.name
}

data "nebius_registry_v1_registry" "regional" {
  count = try(var.regional_registry.existing_id != null, false) ? 1 : 0
  id    = var.regional_registry.existing_id

  lifecycle {
    postcondition {
      condition     = self.parent_id == var.parent_id
      error_message = "The existing regional registry must belong to the cluster's project."
    }
  }
}

locals {
  regional_registry = one(concat(nebius_registry_v1_registry.regional[*], data.nebius_registry_v1_registry.regional[*]))
}

resource "nebius_iam_v1_access_permit" "regional_registry_publisher" {
  count       = try(var.regional_registry.publisher_group_id != null, false) ? 1 : 0
  parent_id   = var.regional_registry.publisher_group_id
  resource_id = local.regional_registry.id
  role        = "editor"
}
