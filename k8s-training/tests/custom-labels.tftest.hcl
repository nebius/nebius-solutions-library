mock_provider "helm" {}
mock_provider "kubernetes" {}
mock_provider "kubectl" {}
mock_provider "random" {}
mock_provider "http" {}
mock_provider "time" {}
mock_provider "units" {}

variables {
  tenant_id   = "tenant-test-only"
  parent_id   = "project-test-only"
  subnet_id   = "vpcsubnet-test-only"
  region      = "eu-west1"
  iam_token   = "test-token"
  k8s_version = "1.35"
  ssh_public_key = {
    key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITest custom-labels"
  }
  gpu_nodes_platform = "gpu-h200-sxm"
  gpu_nodes_preset   = "8gpu-128vcpu-1600gb"
  loki = {
    enabled = false
  }
}

run "default_labels_are_unchanged" {
  command = plan

  plan_options {
    target = [
      nebius_mk8s_v1_cluster.k8s-cluster,
      nebius_mk8s_v1_node_group.cpu-only,
      nebius_mk8s_v1_node_group.gpu,
    ]
  }

  assert {
    condition     = nebius_mk8s_v1_cluster.k8s-cluster.labels == tomap({ "library-solution" = "k8s-training" })
    error_message = "Cluster should only carry the library label by default."
  }

  assert {
    condition     = nebius_mk8s_v1_node_group.cpu-only.labels == tomap({ "library-solution" = "k8s-training" })
    error_message = "CPU node group should only carry the library label by default."
  }

  assert {
    condition     = nebius_mk8s_v1_node_group.gpu[0].labels == tomap({ "library-solution" = "k8s-training" })
    error_message = "GPU node group should only carry the library label by default."
  }
}

run "custom_labels_are_applied_and_library_label_wins" {
  command = plan

  variables {
    cluster_labels   = { team = "ml", "library-solution" = "overridden" }
    cpu_nodes_labels = { node-type = "cpu" }
    gpu_nodes_labels = { node-type = "gpu" }
  }

  plan_options {
    target = [
      nebius_mk8s_v1_cluster.k8s-cluster,
      nebius_mk8s_v1_node_group.cpu-only,
      nebius_mk8s_v1_node_group.gpu,
    ]
  }

  assert {
    condition     = nebius_mk8s_v1_cluster.k8s-cluster.labels == tomap({ team = "ml", "library-solution" = "k8s-training" })
    error_message = "Cluster labels must merge custom labels, with the library label taking precedence."
  }

  assert {
    condition     = nebius_mk8s_v1_node_group.cpu-only.labels == tomap({ node-type = "cpu", "library-solution" = "k8s-training" })
    error_message = "CPU node group must carry custom labels plus the library label."
  }

  assert {
    condition     = nebius_mk8s_v1_node_group.gpu[0].labels == tomap({ node-type = "gpu", "library-solution" = "k8s-training" })
    error_message = "GPU node group must carry custom labels plus the library label."
  }
}
