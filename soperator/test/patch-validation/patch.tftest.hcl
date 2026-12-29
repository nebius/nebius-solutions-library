mock_provider "nebius" {
  mock_resource "nebius_compute_v1_filesystem" {
    override_during = plan
    defaults = {
      status = { size_bytes = 1099511627776 }
    }
  }
}
mock_provider "flux" {}
mock_provider "units" {}
mock_provider "string-functions" {}
mock_provider "kubernetes" {}
mock_provider "helm" {}
mock_provider "local" {}

override_resource {
  target          = module.k8s.nebius_mk8s_v1_cluster.this
  override_during = plan
  values = {
    id = "mk8scluster-test"
  }
}

override_resource {
  target          = module.k8s.nebius_vpc_v1_allocation.this
  override_during = plan
  values = {
    id = "vpcallocation-test"
  }
}

variables {
  region             = "eu-west2"
  iam_tenant_id      = "tenant-test"
  iam_project_id     = "project-test"
  o11y_iam_tenant_id = "tenant-test"
  o11y_profile       = "profile-test"
  vpc_subnet_id      = "vpcsubnet-test"
  production         = false

  active_checks_scope              = "essential"
  company_name                     = "patch-test"
  slurm_login_ssh_root_public_keys = ["ssh-ed25519 test"]
  sizing_tier_override             = "S"
  nfs                              = { enabled = false }
  backups_enabled                  = "force_disable"

  # Use planned filesystems because the recipe defers existing filesystem reads until apply.
  filesystem_jail = {
    spec = {
      type                 = "NETWORK_SSD"
      size_gibibytes       = 1024
      block_size_kibibytes = 4
    }
  }
  filesystem_jail_submounts = [{
    name       = "data"
    mount_path = "/data"
    spec = {
      type                 = "NETWORK_SSD"
      size_gibibytes       = 1024
      block_size_kibibytes = 4
    }
  }]

  slurm_nodesets_partitions = [
    {
      name     = "main"
      is_all   = true
      topology = "flat"
      config   = "Default=YES PriorityTier=10 PreemptMode=OFF MaxTime=INFINITE State=UP OverSubscribe=YES"
    },
    {
      name   = "hidden"
      is_all = true
      config = "Default=NO PriorityTier=10 PreemptMode=OFF Hidden=YES MaxTime=INFINITE State=UP OverSubscribe=YES"
    },
  ]
}

run "helm_values" {
  command = plan

  variables {
    slurm_nodeset_workers = [{
      name                  = "cpu"
      size                  = 1
      resource              = { platform = "cpu-d3", preset = "16vcpu-64gb" }
      node_local_image_disk = { enabled = false }
    }]
  }

  plan_options {
    target = [
      module.slurm.helm_release.soperator_fluxcd_bootstrap,
      module.slurm.helm_release.soperator_fluxcd_cm,
      module.slurm.helm_release.soperator_fluxcd_ad_hoc_cm,
    ]
  }
}

run "gpu_node" {
  command = plan

  variables {
    region = "eu-north1"
    slurm_nodeset_workers = [{
      name                  = "gpu"
      size                  = 1
      resource              = { platform = "gpu-h100-sxm", preset = "8gpu-128vcpu-1600gb" }
      gpu_cluster           = { id = "gpucluster-test" }
      node_local_image_disk = { enabled = false }
    }]
  }

  plan_options {
    target = [module.k8s.nebius_mk8s_v1_node_group.worker_v2]
  }
}
