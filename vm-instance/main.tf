resource "nebius_compute_v1_gpu_cluster" "gpu-cluster" {
  count             = var.fabric != "" ? 1 : 0 # Create the resource only if fabric is set
  infiniband_fabric = var.fabric
  parent_id         = var.parent_id
  name              = join("-", [var.fabric, "cluster"])
}


module "instance-module" {
  source                         = "../modules/instance"
  parent_id                      = var.parent_id
  region                         = var.region
  subnet_id                      = var.subnet_id
  count                          = var.instance_count
  gpu_cluster                    = var.fabric != "" ? nebius_compute_v1_gpu_cluster.gpu-cluster[0].id : ""
  instance_name                  = "instance-${count.index}"
  users                          = var.users
  preset                         = var.preset
  platform                       = var.platform
  boot_disk_size_gb              = var.boot_disk_size_gb
  boot_image_family              = var.boot_image_family
  boot_disk_snapshot_id          = var.boot_disk_snapshot_id
  shared_filesystem_id           = var.shared_filesystem_id
  shared_filesystem_mount        = var.shared_filesystem_mount
  extra_path                     = var.extra_path
  add_extra_storage              = var.add_extra_storage
  extra_storage_size_gb          = var.extra_storage_size_gb
  extra_storage_class            = var.extra_storage_class
  public_ip                      = var.public_ip
  mount_bucket                   = var.mount_bucket
  s3_mount_path                  = var.s3_mount_path
  aws_access_key_id              = var.aws_access_key_id
  aws_secret_access_key          = var.aws_secret_access_key
  preemptible                    = var.preemptible
  reservation_ids                = var.reservation_ids
  reservation_policy             = var.reservation_policy
  enable_local_disks             = var.enable_local_disks
  local_disks_dependent_services = var.local_disks_dependent_services
  local_disks_expected_count     = var.local_disks_expected_count
  local_disks_mount_mode         = var.local_disks_mount_mode
  local_nvme_drives_path         = var.local_nvme_drives_path
}
