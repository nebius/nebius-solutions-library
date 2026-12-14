mock_provider "helm" {}
mock_provider "kubernetes" {}
mock_provider "local" {}

variables {
  name                       = "image-versions-test"
  cluster_name               = "image-versions-test"
  operator_version           = "5.1.0"
  iam_tenant_id              = "tenant-test"
  iam_project_id             = "project-test"
  k8s_cluster_context        = "test-context"
  k8s_cluster_id             = "mk8scluster-test"
  flux_namespace             = "flux-system"
  login_ssh_root_public_keys = ["ssh-ed25519 test"]
  accounting_enabled         = true
  sssd_enabled               = true
  telemetry_enabled          = false
  backups_config             = null
  node_count = {
    controller = 1
    login      = 1
    worker     = [1]
  }
  node_capacity = {
    system     = { cpu_cores = 16, memory_gibibytes = 64, ephemeral_storage_gibibytes = 128 }
    controller = { cpu_cores = 16, memory_gibibytes = 64, ephemeral_storage_gibibytes = 128 }
    login      = { cpu_cores = 16, memory_gibibytes = 64, ephemeral_storage_gibibytes = 128 }
    worker     = [{ cpu_cores = 16, memory_gibibytes = 64, ephemeral_storage_gibibytes = 128, gpus = 0 }]
    accounting = { cpu_cores = 7, memory_gibibytes = 26, ephemeral_storage_gibibytes = 60 }
  }
  filestores = {
    jail           = { size_gibibytes = 1024, device = "virtiofs" }
    jail_submounts = []
  }
}

run "ubuntu_selection_reaches_all_image_consumers" {
  command = plan
  variables {
    ubuntu_version = "26.04"
  }
  plan_options {
    target = [helm_release.soperator_fluxcd_cm]
  }
  assert {
    condition = alltrue([
      for component in ["slurmCluster", "soperatorActiveChecks"] :
      yamldecode(yamldecode(helm_release.soperator_fluxcd_cm.values[0]).resources[0].data["values.yaml"])[component].values.ubuntuVersion == "26.04" &&
      !can(yamldecode(yamldecode(helm_release.soperator_fluxcd_cm.values[0]).resources[0].data["values.yaml"])[component].values.cudaVersion)
    ])
    error_message = "The chart must receive the selected Ubuntu release and choose its own CUDA default."
  }
  assert {
    condition     = yamldecode(local.flux_release_rendered_nodesets).nodesets.values == { ubuntuVersion = "26.04" }
    error_message = "NodeSets must receive the same image selection."
  }
}
