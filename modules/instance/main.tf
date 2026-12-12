data "nebius_compute_v1_disk_snapshot" "boot-disk" {
  count = var.boot_disk_snapshot_id == null ? 0 : 1
  id    = var.boot_disk_snapshot_id
}

resource "nebius_compute_v1_disk" "boot-disk" {
  parent_id           = var.parent_id
  name                = join("-", ["instance-boot-disk", var.instance_name])
  block_size_bytes    = 4096
  size_bytes          = 1024 * 1024 * 1024 * var.boot_disk_size_gb
  type                = "NETWORK_SSD"
  source_image_family = var.boot_disk_snapshot_id == null ? { image_family = local.boot_image_family } : null
  source_snapshot_id  = var.boot_disk_snapshot_id

  lifecycle {
    precondition {
      condition     = var.boot_disk_snapshot_id == null || var.boot_image_family == null
      error_message = "Set either boot_disk_snapshot_id or boot_image_family, not both."
    }

    precondition {
      condition = var.boot_disk_snapshot_id == null ? true : (
        data.nebius_compute_v1_disk_snapshot.boot-disk[0].parent_id == var.parent_id
      )
      error_message = "The boot disk snapshot must belong to the same project as the VM."
    }

    precondition {
      condition = var.boot_disk_snapshot_id == null ? true : (
        data.nebius_compute_v1_disk_snapshot.boot-disk[0].status.state == "READY"
      )
      error_message = "The boot disk snapshot must be in READY state."
    }

    precondition {
      condition = var.boot_disk_snapshot_id == null ? true : (
        1024 * 1024 * 1024 * var.boot_disk_size_gb >=
        data.nebius_compute_v1_disk_snapshot.boot-disk[0].status.content_size_bytes
      )
      error_message = "boot_disk_size_gb must be at least as large as the snapshot content size."
    }
  }
}

resource "nebius_compute_v1_disk" "extra-storage-disk" {
  count            = var.add_extra_storage ? 1 : 0
  parent_id        = var.parent_id
  name             = join("-", ["extra-storage-disk", var.instance_name])
  block_size_bytes = 4096
  size_bytes       = 1024 * 1024 * 1024 * var.extra_storage_size_gb
  type             = var.extra_storage_class
}


resource "nebius_compute_v1_instance" "instance" {
  parent_id = var.parent_id
  name      = var.instance_name

  network_interfaces = [
    {
      name              = "eth0"
      subnet_id         = var.subnet_id
      ip_address        = {}
      public_ip_address = var.public_ip ? {} : null
    }
  ]

  resources = {
    platform = var.platform
    preset   = var.preset
  }

  boot_disk = {
    attach_mode   = "READ_WRITE"
    existing_disk = nebius_compute_v1_disk.boot-disk
  }

  preemptible = var.preemptible ? {
    on_preemption = "STOP"
    priority      = 3
  } : null

  follows_spot_price = var.preemptible ? {} : null

  recovery_policy = var.preemptible ? "FAIL" : "RECOVER"

  reservation_policy = (var.reservation_policy != "" || length(var.reservation_ids) > 0) ? {
    policy          = var.reservation_policy != "" ? var.reservation_policy : "STRICT"
    reservation_ids = length(var.reservation_ids) > 0 ? var.reservation_ids : null
  } : null



  gpu_cluster = var.gpu_cluster != "" ? { id = var.gpu_cluster } : {}
  local_disks = var.enable_local_disks ? {
    passthrough_group = {
      requested = true
    }
  } : null

  secondary_disks = var.add_extra_storage ? [
    {
      attach_mode = "READ_WRITE"
      existing_disk = {
        id = nebius_compute_v1_disk.extra-storage-disk[0].id
      }
    }
  ] : []

  filesystems = var.shared_filesystem_id != "" ? [
    {
      attach_mode = "READ_WRITE"
      existing_filesystem = {
        id = var.shared_filesystem_id
      }
      mount_tag = "filesystem-0"
    }
  ] : []


  cloud_init_user_data = templatefile("${path.module}/../cloud-init/simple-setup-init.tftpl", {
    local_nvme_script              = file("${path.module}/../cloud-init/prepare-local-nvme.sh"),
    region                         = var.region,
    users                          = local.users,
    extra_path                     = local.extra_path,
    extra_disk_id                  = local.extra_disk_id,
    shared_filesystem_id           = var.shared_filesystem_id,
    shared_filesystem_mount        = var.shared_filesystem_mount,
    aws_access_key_id              = var.aws_access_key_id,
    aws_secret_access_key          = var.aws_secret_access_key,
    mount_bucket                   = var.mount_bucket,
    s3_mount_path                  = var.s3_mount_path
    enable_local_disks             = var.enable_local_disks
    local_disks_dependent_services = var.local_disks_dependent_services
    local_disks_expected_count     = var.local_disks_expected_count
    local_disks_mount_mode         = var.local_disks_mount_mode
    local_nvme_drives_path         = var.local_nvme_drives_path
  })
}

resource "local_file" "cloud_init_variables_log" {
  content  = local.cloud_init_log
  filename = "${path.module}/cloud-init-variables.log"


}
