variable "parent_id" {
  type        = string
  description = "Id of the folder where the resources going to be created."
}

variable "subnet_id" {
  type        = string
  description = "ID of the subnet."
}

variable "instance_count" {
  type        = number
  description = "Number of instances"
  default     = 1
}


variable "instance_name" {
  type        = string
  description = "name of the instance"
  default     = "instance"
}

variable "platform" {
  description = "VM platform."
  type        = string
  default     = "cpu-d3"
}

variable "preset" {
  description = "VM resources preset."
  type        = string
  default     = "16vcpu-64gb"
}

variable "users" {
  description = "List of users with their SSH keys"
  type = list(object({
    user_name      = string
    ssh_public_key = optional(string)                      # Inline SSH key
    ssh_key_path   = optional(string, "~/.ssh/id_rsa.pub") # Path to SSH key file
  }))
  default = []
  validation {
    condition = alltrue([
      for user in var.users : user.ssh_public_key != null || fileexists(user.ssh_key_path)
    ])
    error_message = "Each user must have at least one SSH key defined as 'ssh_public_key' or 'ssh_key_path'."
  }
}

variable "shared_filesystem_id" {
  description = "Id of an existing shared file system"
  type        = string
  default     = ""
}

variable "shared_filesystem_mount" {
  description = "mounting point of the shared file system"
  type        = string
  default     = "/mnt/share"
}

variable "region" {
  type        = string
  description = "region"
  default     = "eu-west2"
}

variable "boot_image_family" {
  type        = string
  description = "Boot image family."
  default     = null
}

variable "add_extra_storage" {
  type        = bool
  default     = false
  description = "if true, a new disk will be created and mounted <extra_path>"
}

variable "extra_path" {
  type        = string
  default     = "/mnt/storage"
  description = "Folder where the network storage will be mounted on"
}
variable "extra_storage_class" {
  type        = string
  default     = "NETWORK_SSD"
  description = "Network type of additional disk being added"
}

variable "extra_storage_size_gb" {
  type        = number
  default     = 50
  description = "size of the newly created extra storage"
}

variable "boot_disk_size_gb" {
  type        = number
  default     = 500
  description = "size of boot disk"
}

variable "boot_disk_snapshot_id" {
  type        = string
  default     = null
  description = "ID of a project-local disk snapshot used to initialize each VM boot disk. When null, the default Ubuntu image is used."

  validation {
    condition     = var.boot_disk_snapshot_id == null ? true : trimspace(var.boot_disk_snapshot_id) != ""
    error_message = "boot_disk_snapshot_id must be null or a non-empty disk snapshot ID."
  }
}

variable "public_ip" {
  type        = bool
  default     = true
  description = "attach a public ip to the vm if true"
}

variable "mount_bucket" {
  type        = string
  description = "name of a bucket that should be mounted into fs"
  default     = ""
}

variable "s3_mount_path" {
  type        = string
  description = "mountpoint for s3 mount"
  default     = "/mnt/s3"
}

variable "aws_access_key_id" {
  type        = string
  description = "S3 access key"
  default     = ""
}

variable "aws_secret_access_key" {
  type        = string
  description = "S3 access key"
  default     = ""
}

variable "fabric" {
  type        = string
  description = "if provided, will create gpu cluster in this fabric for all vms"
  default     = ""
}
variable "preemptible" {
  description = "Whether the VM should be preemptible"
  type        = bool
  default     = false
}

variable "reservation_ids" {
  description = "Capacity block group IDs to launch the VMs in, e.g. [\"capacityblockgroup-xxxx\"]. With STRICT (the default when set), VMs never fall back to PAYG."
  type        = list(string)
  default     = []
}

variable "reservation_policy" {
  description = "Capacity block usage policy: AUTO, STRICT or FORBID. Empty defaults to STRICT when reservation_ids is set."
  type        = string
  default     = ""
}

variable "enable_local_disks" {
  description = "Whether to request local NVMe passthrough disks"
  type        = bool
  default     = false

  validation {
    condition = (
      !var.enable_local_disks ||
      (
        var.platform == "gpu-b300-sxm" &&
        var.preset == "8gpu-192vcpu-2768gb"
      )
    )
    error_message = "Local disks are supported only on B300 platform with preset 8gpu-192vcpu-2768gb."
  }
}

variable "local_disks_mount_mode" {
  description = "How cloud-init should mount requested local NVMe disks. Use 'raid0' for a single RAID0 mount or 'raw' to mount each device separately."
  type        = string
  default     = "raid0"

  validation {
    condition     = contains(["raid0", "raw"], var.local_disks_mount_mode)
    error_message = "Local disks mount mode must be one of: raid0, raw."
  }
}

variable "local_nvme_drives_path" {
  description = "Dedicated local disk mount: /scratch, /mnt/<name>, or /srv/<name>"
  type        = string
  default     = "/scratch"
  validation {
    condition     = can(regex("^/(scratch|mnt/[a-zA-Z0-9_-]+|srv/[a-zA-Z0-9_-]+)$", var.local_nvme_drives_path))
    error_message = "Use /scratch, /mnt/<name>, or /srv/<name> with a simple directory name."
  }
}

variable "local_disks_expected_count" {
  description = "Expected NVMe device count for this allocation; discovery fails closed on mismatch"
  type        = number
  default     = 6
  validation {
    condition     = var.local_disks_expected_count > 0 && floor(var.local_disks_expected_count) == var.local_disks_expected_count
    error_message = "Expected disk count must be a positive integer."
  }
}

variable "local_disks_dependent_services" {
  description = "Systemd services that must wait for successful NVMe preparation"
  type        = set(string)
  default     = []
  validation {
    condition     = alltrue([for name in var.local_disks_dependent_services : can(regex("^[a-zA-Z0-9_-]+[.]service$", name)) && name != "local-nvme.service"])
    error_message = "Use simple service names ending in .service, excluding local-nvme.service."
  }
}
