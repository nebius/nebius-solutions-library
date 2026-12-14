mock_provider "nebius" {}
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
}

run "cpu_accepts_resolute" {
  command = plan
  variables {
    ubuntu_version        = "26.04"
    slurm_nodeset_workers = [var.cpu_worker]
  }
  plan_options {
    target = [module.slurm.helm_release.soperator_fluxcd_cm]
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
    platform_cuda_versions = { gpu-b300-sxm = "13.0.3" }
  }
  assert {
    condition     = try(yamldecode(module.slurm.debug_flux_release_nodesets_rendered).nodesets.values.cudaVersion, null) == "13.0.3"
    error_message = "The NodeSets chart must receive the GPU platform's CUDA override when the first worker group is CPU-only."
  }
}
