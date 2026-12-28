mock_provider "nebius" {
  mock_resource "nebius_compute_v1_gpu_cluster" {
    override_during = plan
    defaults        = { id = "computegpucluster-test" }
  }
}
mock_provider "flux" {}
mock_provider "units" {}
mock_provider "string-functions" {}
mock_provider "kubernetes" {}
mock_provider "helm" {}

variables {
  company_name                     = "ubuntu-test"
  slurm_login_ssh_root_public_keys = ["ssh-ed25519 test"]
  sizing_tier_override             = "S"
  nfs                              = { enabled = false }
  nfs_in_k8s                       = { enabled = false }
  slurm_nodesets_partitions = [
    { name = "main", is_all = true, topology = "flat", config = "Default=YES" },
    { name = "hidden", is_all = true, config = "Hidden=YES" },
  ]
  cpu_worker = {
    name                  = "cpu"
    size                  = 1
    resource              = { platform = "cpu-d3", preset = "16vcpu-64gb" }
    node_local_image_disk = { enabled = false }
  }
  gpu_worker = {
    name                  = "gpu"
    size                  = 0
    resource              = { platform = "gpu-b300-sxm", preset = "8gpu-192vcpu-2768gb" }
    node_local_image_disk = { enabled = false }
  }
  mixed_gpu_workers = [
    for platform in ["gpu-h100-sxm", "gpu-h200-sxm"] : {
      name                  = platform
      size                  = 1
      resource              = { platform = platform, preset = "8gpu-128vcpu-1600gb" }
      gpu_cluster           = { infiniband_fabric = "fabric-test" }
      node_local_image_disk = { enabled = false }
    }
  ]
}

run "default_ubuntu_on_gpu" {
  command = plan
  variables {
    slurm_nodeset_workers = [var.gpu_worker]
  }
  plan_options {
    target = [module.slurm.helm_release.soperator_fluxcd_cm]
  }
  assert {
    condition     = var.ubuntu_version == "24.04"
    error_message = "The default Ubuntu release must remain 24.04."
  }
  assert {
    condition     = yamldecode(module.slurm.debug_flux_release_nodesets_rendered).nodesets.values.cudaVersion == "13.4.3"
    error_message = "Ubuntu 24.04 must render the pinned CUDA 13.4.3 version."
  }
}

run "cpu_accepts_resolute" {
  command = plan
  variables {
    ubuntu_version        = "26.04"
    slurm_nodeset_workers = [var.cpu_worker]
  }
  assert {
    condition     = yamldecode(module.slurm.debug_flux_release_nodesets_rendered).nodesets.values.cudaVersion == "13.5.0"
    error_message = "CPU workers on Ubuntu 26.04 must render the pinned CUDA version."
  }
  assert {
    condition = alltrue([
      for platforms in values(module.resources.ubuntu_versions_by_region_platform) :
      contains(platforms["cpu-d3"], var.ubuntu_version)
    ])
    error_message = "CPU-only clusters must support Ubuntu 26.04 in every region."
  }
}

run "mixed_workers_reject_resolute" {
  command = plan
  variables {
    ubuntu_version        = "26.04"
    slurm_nodeset_workers = [var.cpu_worker, var.gpu_worker]
  }
  plan_options {
    target = [module.slurm.helm_release.soperator_fluxcd_cm]
  }
  expect_failures = [var.ubuntu_version]
}

run "cpu_first_mixed_workers_use_gpu_cuda_override" {
  command = plan
  variables {
    slurm_nodeset_workers  = [var.cpu_worker, var.gpu_worker]
    platform_cuda_versions = { gpu-b300-sxm = "13.4.3" }
  }
  assert {
    condition     = try(yamldecode(module.slurm.debug_flux_release_nodesets_rendered).nodesets.values.cudaVersion, null) == "13.4.3"
    error_message = "The NodeSets chart must receive the GPU platform's CUDA override when the first worker group is CPU-only."
  }
}

run "unlisted_gpu_uses_pinned_default" {
  command = plan
  variables {
    slurm_nodeset_workers  = [var.gpu_worker]
    platform_cuda_versions = { gpu-h100-sxm = "13.5.0" }
  }
  assert {
    condition     = yamldecode(module.slurm.debug_flux_release_nodesets_rendered).nodesets.values.cudaVersion == "13.4.3"
    error_message = "An override for an absent platform must preserve the configured worker platform's pin."
  }
}

run "partial_override_matches_platform_default" {
  command = plan
  variables {
    region                 = "eu-north1"
    slurm_nodeset_workers  = var.mixed_gpu_workers
    platform_cuda_versions = { gpu-h100-sxm = "13.4.3" }
  }
  assert {
    condition     = yamldecode(module.slurm.debug_flux_release_nodesets_rendered).nodesets.values.cudaVersion == "13.4.3"
    error_message = "The shared jail must use the version common to both GPU platforms."
  }
}

run "unsupported_cuda_override_is_rejected" {
  command = plan
  variables {
    slurm_nodeset_workers  = [var.gpu_worker]
    platform_cuda_versions = { gpu-b300-sxm = "13.5.0" }
  }
  expect_failures = [terraform_data.check_driver_presets]
}

run "allowed_override_conflicts_with_other_platform_pin" {
  command = plan
  variables {
    region                 = "eu-north1"
    slurm_nodeset_workers  = var.mixed_gpu_workers
    platform_cuda_versions = { gpu-h100-sxm = "13.5.0" }
  }

  # Model a release with two valid H100 variants. Only the shared-jail check should reject this mix.
  override_module {
    target          = module.resources
    override_during = plan
    outputs = {
      cuda_versions_by_ubuntu_platform = {
        "24.04" = {
          gpu-h100-sxm = { default = "13.4.3", allowed = ["13.4.3", "13.5.0"] }
          gpu-h200-sxm = { default = "13.4.3", allowed = ["13.4.3"] }
        }
      }
      ubuntu_versions_by_region_platform = {
        eu-north1 = { cpu-d3 = ["24.04"], gpu-h100-sxm = ["24.04"], gpu-h200-sxm = ["24.04"] }
      }
    }
  }
  plan_options {
    target = [terraform_data.check_driver_presets]
  }
  expect_failures = [terraform_data.check_driver_presets]
}
