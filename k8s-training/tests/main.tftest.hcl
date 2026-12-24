###GLOBALVARIABLES OWERWITE BLOCK###
variables {
  gpu_nodes_platform    = "gpu-h200-sxm"
  gpu_nodes_preemptible = false
  gpu_nodes_preset      = "8gpu-128vcpu-1600gb"
  loki = {
    enabled = false
  }
}
######
run "k8s_training_apply" {
  command = apply
  plan_options {
    target = [
      nebius_mk8s_v1_cluster.k8s-cluster
    ]
  }
}

run "k8s_node_groups_training_apply" {
  command = apply
  plan_options {
    target = [
      nebius_mk8s_v1_node_group.cpu-only,
      nebius_mk8s_v1_node_group.gpu
    ]
  }
}

run "full_training_apply" {
  command = apply
}

run "test_mode_k8s_training_apply" {
  command = apply

  variables {
    test_mode = true
    kueue = {
      enabled = true
    }
  }

  assert {
    condition     = module.nccl-test[0].helm_release_status == "deployed"
    error_message = "Fail to deploy helm nccl-test release ${module.nccl-test[0].helm_release_status}"
  }

  assert {
    condition = length(data.kubernetes_resources.kueue_webhooks) == 2 && alltrue([
      for configs in data.kubernetes_resources.kueue_webhooks : length([
        for hook in one(configs.objects).webhooks : hook.name
        if contains(["mpod.kb.io", "vpod.kb.io"], hook.name) &&
        hook.failurePolicy == "Fail" &&
        try(hook.namespaceSelector.matchLabels["kueue.nebius.com/managed"], "") == "true"
      ]) == 1
    ])
    error_message = "Both Kueue Pod webhooks must fail closed only in opted-in namespaces."
  }
}

run "deploy_ray_on_existing_cluster" {
  command = apply

  variables {
    test_mode              = false
    enable_kuberay_cluster = true
  }
}
