mock_provider "nebius" {
  mock_data "nebius_compute_v1_disk_snapshot" {
    defaults = {
      parent_id = "project-e00000000000000000"
      status = {
        state              = "READY"
        content_size_bytes = 53687091200
      }
    }
  }
}
mock_provider "local" {}

variables {
  parent_id         = "project-e00000000000000000"
  subnet_id         = "vpcsubnet-e00000000000000000"
  region            = "eu-west2"
  platform          = "cpu-d3"
  preset            = "16vcpu-64gb"
  users             = []
  boot_disk_size_gb = 50
}

run "default_image_without_snapshot" {
  command = plan
  module {
    source = "../modules/instance"
  }
  assert {
    condition     = length(data.nebius_compute_v1_disk_snapshot.boot-disk) == 0
    error_message = "Image-backed deployments must not read a snapshot."
  }
  assert {
    condition     = nebius_compute_v1_disk.boot-disk.source_snapshot_id == null && nebius_compute_v1_disk.boot-disk.source_image_family.image_family == "ubuntu24.04-cuda12"
    error_message = "The default image-backed boot path must be preserved."
  }
}

run "b300_default_image" {
  command = plan
  module {
    source = "../modules/instance"
  }
  variables {
    platform = "gpu-b300-sxm"
    preset   = "8gpu-192vcpu-2768gb"
  }
  assert {
    condition     = nebius_compute_v1_disk.boot-disk.source_image_family.image_family == "ubuntu24.04-cuda13.0"
    error_message = "B300 must retain its CUDA 13 image default."
  }
}

run "snapshot_boot_disk" {
  command = plan
  module {
    source = "../modules/instance"
  }
  variables {
    boot_disk_snapshot_id = "computedisksnapshot-e00000000000000000"
  }
  assert {
    condition     = nebius_compute_v1_disk.boot-disk.source_snapshot_id == "computedisksnapshot-e00000000000000000" && nebius_compute_v1_disk.boot-disk.source_image_family == null
    error_message = "Snapshot boot must select the snapshot instead of an image."
  }
  assert {
    condition     = nebius_compute_v1_disk.boot-disk.size_bytes == 53687091200
    error_message = "An equal-sized disk must be accepted."
  }
}

run "snapshot_larger_disk" {
  command = plan
  module {
    source = "../modules/instance"
  }
  variables {
    boot_disk_snapshot_id = "computedisksnapshot-e00000000000000000"
    boot_disk_size_gb     = 100
  }
  assert {
    condition     = nebius_compute_v1_disk.boot-disk.size_bytes == 107374182400
    error_message = "A disk larger than the snapshot must be accepted."
  }
}

run "reject_image_and_snapshot" {
  command = plan
  module {
    source = "../modules/instance"
  }
  variables {
    boot_disk_snapshot_id = "computedisksnapshot-e00000000000000000"
    boot_image_family     = "ubuntu24.04-driverless"
  }
  expect_failures = [nebius_compute_v1_disk.boot-disk]
}

run "reject_foreign_project" {
  command = plan
  module {
    source = "../modules/instance"
  }
  variables {
    boot_disk_snapshot_id = "computedisksnapshot-e00000000000000000"
  }
  override_data {
    target = data.nebius_compute_v1_disk_snapshot.boot-disk[0]
    values = {
      parent_id = "project-e00000000000000001"
      status = {
        state              = "READY"
        content_size_bytes = 53687091200
      }
    }
  }
  expect_failures = [nebius_compute_v1_disk.boot-disk]
}

run "reject_unready_snapshot" {
  command = plan
  module {
    source = "../modules/instance"
  }
  variables {
    boot_disk_snapshot_id = "computedisksnapshot-e00000000000000000"
  }
  override_data {
    target = data.nebius_compute_v1_disk_snapshot.boot-disk[0]
    values = {
      parent_id = "project-e00000000000000000"
      status = {
        state              = "CREATING"
        content_size_bytes = 53687091200
      }
    }
  }
  expect_failures = [nebius_compute_v1_disk.boot-disk]
}

run "reject_undersized_disk" {
  command = plan
  module {
    source = "../modules/instance"
  }
  variables {
    boot_disk_snapshot_id = "computedisksnapshot-e00000000000000000"
    boot_disk_size_gb     = 49
  }
  expect_failures = [nebius_compute_v1_disk.boot-disk]
}

run "reject_blank_snapshot_id" {
  command = plan
  module {
    source = "../modules/instance"
  }
  variables {
    boot_disk_snapshot_id = "   "
  }
  expect_failures = [var.boot_disk_snapshot_id]
}

run "explicit_image_without_snapshot" {
  command = plan
  module {
    source = "../modules/instance"
  }
  variables {
    boot_image_family = "ubuntu24.04-driverless"
  }
  assert {
    condition     = nebius_compute_v1_disk.boot-disk.source_image_family.image_family == "ubuntu24.04-driverless"
    error_message = "An explicit image family must still be honored without a snapshot."
  }
}

run "reject_empty_snapshot_id" {
  command = plan
  module {
    source = "../modules/instance"
  }
  variables {
    boot_disk_snapshot_id = ""
  }
  expect_failures = [var.boot_disk_snapshot_id]
}

run "root_module_plans_multiple_snapshot_instances" {
  command = plan
  variables {
    boot_disk_snapshot_id = "computedisksnapshot-e00000000000000000"
    instance_count        = 2
    enable_local_disks    = false
  }
  assert {
    condition     = length(module.instance-module) == 2
    error_message = "The root solution must plan every requested snapshot-backed instance."
  }
}
