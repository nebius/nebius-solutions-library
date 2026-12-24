variable "tenant_id" {
  description = "Tenant ID."
  type        = string
}

variable "parent_id" {
  description = "Project ID."
  type        = string
}

variable "subnet_id" {
  description = "Subnet ID."
  type        = string
}

variable "name_prefix" {
  description = "Prefix for the names of the instances, boot disks and service account. Set a unique value to deploy more than one relay set in the same project."
  type        = string
  default     = "tailscale-peer-relay"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,23}$", var.name_prefix))
    error_message = "name_prefix must start with a lowercase letter, contain only lowercase letters, digits and dashes, and be at most 24 characters long."
  }
}

# SSH access
variable "ssh_user_name" {
  description = "SSH username."
  type        = string
  default     = "ubuntu"
}

variable "ssh_public_key" {
  description = "SSH Public Key to access the cluster nodes."
  type = object({
    key  = optional(string),
    path = optional(string, "~/.ssh/id_rsa.pub")
  })
  default = {}
  validation {
    condition     = var.ssh_public_key.key != null || fileexists(var.ssh_public_key.path)
    error_message = "SSH Public Key must be set by `key` or file `path` ${var.ssh_public_key.path}"
  }
}

variable "ssh_private_key_path" {
  description = "Optional private SSH key path used by Terraform test_mode remote checks."
  type        = string
  default     = null
}

variable "nebius_cli_install_url" {
  description = "Nebius CLI installer URL used by the relay cloud-init."
  type        = string
  default     = "https://artifacts.nebius.cloud/cli/install.sh"

  validation {
    condition     = can(regex("^https://[^'[:space:]]+$", var.nebius_cli_install_url))
    error_message = "nebius_cli_install_url must be an HTTPS URL without whitespace or shell quotes."
  }
}

variable "nebius_api_endpoint" {
  description = "Nebius API endpoint used by the CLI profile created on the relay instances."
  type        = string
  default     = "api.nebius.cloud"

  validation {
    condition     = can(regex("^[A-Za-z0-9.-]+(:[0-9]+)?$", var.nebius_api_endpoint))
    error_message = "nebius_api_endpoint must be a hostname with an optional port."
  }
}

variable "tailscale" {
  type = object({
    auth_mysterybox_secret_id = string
    relay_server_port         = optional(number, 40000)
    instance_count            = optional(number, 1)
    instance_platform         = optional(string, "cpu-d3")
    instance_preset           = optional(string, "4vcpu-16gb")
    version                   = string
  })
  validation {
    condition     = trimspace(var.tailscale.version) != ""
    error_message = "`tailscale.version` is required and cannot be empty."
  }
  validation {
    condition     = trimspace(var.tailscale.auth_mysterybox_secret_id) != ""
    error_message = "`tailscale.auth_mysterybox_secret_id` is required and cannot be empty."
  }
}

variable "test_mode" {
  description = "Switch between real usage and testing."
  type        = bool
  default     = false
}
