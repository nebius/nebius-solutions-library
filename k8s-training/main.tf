resource "nebius_mk8s_v1_cluster" "k8s-cluster" {
  parent_id = var.parent_id
  name      = var.cluster_name
  control_plane = {
    endpoints = {
      public_endpoint = var.mk8s_cluster_public_endpoint ? {} : null
    }
    etcd_cluster_size = var.etcd_cluster_size
    subnet_id         = var.subnet_id
    version           = var.k8s_version
  }
}

module "cilium-egress-gateway" {
  count  = var.enable_egress_gateway ? 1 : 0
  source = "../modules/cilium-egress-gateway"

  mk8s_cluster_id = resource.nebius_mk8s_v1_cluster.k8s-cluster.id
  mk8s_version    = var.k8s_version
  project_id      = var.parent_id
  ssh_user_name   = var.ssh_user_name
  ssh_public_key  = local.ssh_public_key
  subnet_id       = var.subnet_id

  depends_on = [
    resource.nebius_mk8s_v1_node_group.cpu-only
  ]
}

resource "terraform_data" "nat_gateway_validation" {
  count = var.enable_nat_gateway ? 1 : 0

  lifecycle {
    precondition {
      condition     = !var.cpu_nodes_public_ips && !var.gpu_nodes_public_ips
      error_message = "The NAT gateway configuration requires private worker nodes. Set cpu_nodes_public_ips and gpu_nodes_public_ips to false."
    }
    precondition {
      condition     = !var.enable_egress_gateway
      error_message = "Disable enable_egress_gateway when enable_nat_gateway is true."
    }
  }
}

module "nat-gateway" {
  count  = var.enable_nat_gateway ? 1 : 0
  source = "../modules/k8s-nat-gateway"

  name                = "${var.cluster_name}-nat"
  project_id          = var.parent_id
  subnet_id           = var.subnet_id
  cluster_subnet_id   = var.subnet_id
  mk8s_cluster_id     = nebius_mk8s_v1_cluster.k8s-cluster.id
  mk8s_version        = var.k8s_version
  node_count          = var.nat_gateway.node_count
  public_ip_pool_size = var.nat_gateway.public_ip_pool_size
  nodes_platform      = var.nat_gateway.nodes_platform
  nodes_preset        = var.nat_gateway.nodes_preset
  nodes_disk_type     = var.nat_gateway.nodes_disk_type
  nodes_disk_size     = var.nat_gateway.nodes_disk_size
  ssh_user_name       = var.ssh_user_name
  ssh_public_key      = local.ssh_public_key

  # Ordinary workers must start Cilium before the host policy can be applied.
  depends_on = [
    terraform_data.nat_gateway_validation,
    nebius_mk8s_v1_node_group.cpu-only,
  ]
}

data "nebius_iam_v1_group" "editors" {
  count     = var.enable_k8s_node_group_sa ? 1 : 0
  name      = "editors"
  parent_id = var.tenant_id
}

resource "nebius_iam_v1_service_account" "k8s_node_group_sa" {
  count     = var.enable_k8s_node_group_sa ? 1 : 0
  parent_id = var.parent_id
  name      = "${var.cluster_name}-k8s-node-group-sa"
}

resource "nebius_iam_v1_group_membership" "k8s_node_group_sa-admin" {
  count     = var.enable_k8s_node_group_sa ? 1 : 0
  parent_id = data.nebius_iam_v1_group.editors[0].id
  member_id = nebius_iam_v1_service_account.k8s_node_group_sa[count.index].id
}
################
# CPU NODE GROUP
################
resource "nebius_mk8s_v1_node_group" "cpu-only" {

  autoscaling = var.cpu_nodes_autoscaling.enabled ? {
    min_node_count = var.cpu_nodes_autoscaling.min_size == null ? var.cpu_nodes_autoscaling.max_size : var.cpu_nodes_autoscaling.min_size
    max_node_count = var.cpu_nodes_autoscaling.max_size
  } : null

  fixed_node_count = var.cpu_nodes_autoscaling.enabled ? null : var.cpu_nodes_fixed_count


  parent_id = nebius_mk8s_v1_cluster.k8s-cluster.id
  name      = "${var.cluster_name}-ng-cpu"
  labels = {
    "library-solution" : "k8s-training",
  }
  version  = var.k8s_version
  strategy = var.node_group_strategy
  template = {
    boot_disk = {
      size_gibibytes = var.cpu_disk_size
      type           = var.cpu_disk_type
    }

    service_account_id = var.enable_k8s_node_group_sa ? nebius_iam_v1_service_account.k8s_node_group_sa[0].id : null

    network_interfaces = [
      {
        public_ip_address = var.cpu_nodes_public_ips ? {} : null
        subnet_id         = var.subnet_id
      }
    ]
    resources = {
      platform = local.cpu_nodes_platform
      preset   = local.cpu_nodes_preset
    }
    filesystems = var.enable_filestore ? [
      {
        attach_mode = "READ_WRITE"
        mount_tag   = "data"
        existing_filesystem = {
          id   = local.shared-filesystem.id
          size = local.shared-filesystem.size_gibibytes
        }

      }
    ] : null
    underlay_required = false
    preemptible = var.cpu_nodes_preemptible ? {
      on_preemption = "STOP"
      priority      = 3
    } : null
    cloud_init_user_data = templatefile("${path.module}/../modules/cloud-init/k8s-cloud-init.tftpl", {
      enable_filestore         = var.enable_filestore ? "true" : "false",
      filestore_mount_path     = local.filestore.mount_path,
      ssh_user_name            = var.ssh_user_name,
      ssh_public_key           = local.ssh_public_key,
      kubelet_numa_config      = null,
      kubelet_numa_config_yaml = ""
    })
  }
}
#################
# GPU NODE GROUPS
#################
data "nebius_billing_v1_pricing_policy" "gpu_spot" {
  count = var.gpu_node_groups > 0 && var.gpu_nodes_preemptible && var.gpu_nodes_spot_pricing_policy_id != null && !local.gb300_enabled ? 1 : 0

  id = var.gpu_nodes_spot_pricing_policy_id
}

# Validate capped pricing policies once before creating GPU node groups.
resource "terraform_data" "gpu_spot_pricing_validation" {
  count = var.gpu_node_groups > 0 && var.gpu_nodes_spot_pricing_policy_id != null && !local.gb300_enabled ? 1 : 0

  lifecycle {
    precondition {
      condition     = var.gpu_nodes_preemptible
      error_message = "gpu_nodes_spot_pricing_policy_id requires gpu_nodes_preemptible = true."
    }

    precondition {
      condition = var.gpu_nodes_preemptible ? (
        data.nebius_billing_v1_pricing_policy.gpu_spot[0].parent_id == var.parent_id
      ) : true
      error_message = "gpu_nodes_spot_pricing_policy_id must reference a pricing policy in parent_id."
    }

    precondition {
      condition = var.gpu_nodes_preemptible ? (
        try(
          data.nebius_billing_v1_pricing_policy.gpu_spot[0].compute_instance_spec.v1.platform == local.gpu_nodes_platform,
          false
        )
      ) : true
      error_message = "gpu_nodes_spot_pricing_policy_id must reference a pricing policy for the selected GPU platform."
    }
  }
}

resource "nebius_mk8s_v1_node_group" "gpu" {
  count = local.gb300_enabled ? 0 : var.gpu_node_groups

  depends_on = [terraform_data.gpu_spot_pricing_validation]

  lifecycle {
    precondition {
      condition     = !local.enable_gpu_cluster || startswith(local.gpu_nodes_preset, "8gpu-")
      error_message = "GPU clustering requires an 8-GPU preset. Leave 'infiniband_fabric' empty for single-GPU presets such as '${local.gpu_nodes_preset}'."
    }

    precondition {
      condition = (
        !var.gpu_nodes_driverfull_image ||
        (
          (var.mig_strategy == null || var.mig_strategy == "none") &&
          var.mig_parted_config == null
        )
      )
      error_message = "MIG is not supported with gpu_nodes_driverfull_image=true. Use driverless GPU nodes so GPU Operator owns the driver, Toolkit, device plugin, and MIG Manager."
    }

    precondition {
      condition = (
        var.mig_parted_config == null ||
        contains(["single", "mixed"], coalesce(var.mig_strategy, "none"))
      )
      error_message = "mig_parted_config requires mig_strategy to be single or mixed so GPU Operator deploys MIG Manager with a compatible device-plugin strategy."
    }

  }

  autoscaling = var.gpu_nodes_autoscaling.enabled ? {
    min_node_count = var.gpu_nodes_autoscaling.min_size == null ? var.gpu_nodes_autoscaling.max_size : var.gpu_nodes_autoscaling.min_size
    max_node_count = var.gpu_nodes_autoscaling.max_size
  } : null

  fixed_node_count = var.gpu_nodes_autoscaling.enabled ? null : var.gpu_nodes_fixed_count_per_group

  parent_id = nebius_mk8s_v1_cluster.k8s-cluster.id
  name      = "${var.cluster_name}-ng-gpu-${count.index}"
  labels = {
    "library-solution" : "k8s-training",
  }
  version  = var.k8s_version
  strategy = var.node_group_strategy
  template = {
    metadata = {
      labels = merge(
        local.reconcile_mig_config ? {
          "nvidia.com/mig.config" = local.desired_mig_config
        } : {},
        var.gpu_dra.enabled ? {
          "nvidia.com/dra-kubelet-plugin" = "true"
        } : {},
      )
    }

    boot_disk = {
      size_gibibytes = var.gpu_disk_size
      type           = var.gpu_disk_type
    }

    service_account_id = var.enable_k8s_node_group_sa ? nebius_iam_v1_service_account.k8s_node_group_sa[0].id : null

    network_interfaces = [
      {
        subnet_id         = var.subnet_id
        public_ip_address = var.gpu_nodes_public_ips ? {} : null
      }
    ]
    resources = {
      platform = local.gpu_nodes_platform
      preset   = local.gpu_nodes_preset
    }
    filesystems = var.enable_filestore ? [
      {
        attach_mode = "READ_WRITE"
        mount_tag   = "data"
        existing_filesystem = {
          id = local.shared-filesystem.id
        }
      }
    ] : null
    gpu_cluster = local.enable_gpu_cluster ? nebius_compute_v1_gpu_cluster.fabric_2[0] : null
    gpu_settings = (var.gpu_nodes_driverfull_image || var.gpu_dra.enabled) ? {
      dra            = var.gpu_dra.enabled
      drivers_preset = var.gpu_nodes_driverfull_image ? local.device_preset : null
    } : null
    preemptible = var.gpu_nodes_preemptible ? {} : null
    follows_spot_price = (
      var.gpu_nodes_preemptible && var.gpu_nodes_spot_pricing_policy_id == null
    ) ? {} : null
    spot_pricing_policy = (
      var.gpu_nodes_preemptible && var.gpu_nodes_spot_pricing_policy_id != null
      ) ? {
      id = var.gpu_nodes_spot_pricing_policy_id
    } : null

    local_disks = var.gpu_enable_local_disks ? {
      config = {
        kubelet_ephemeral = true
      }
      passthrough_group = {
        requested = true
      }
    } : null

    reservation_policy = var.gpu_nodes_reservation_policy
    underlay_required  = false
    cloud_init_user_data = templatefile("${path.module}/../modules/cloud-init/k8s-cloud-init.tftpl", {
      enable_filestore         = var.enable_filestore ? "true" : "false",
      filestore_mount_path     = local.filestore.mount_path,
      ssh_user_name            = var.ssh_user_name,
      ssh_public_key           = local.ssh_public_key,
      kubelet_numa_config      = local.effective_gpu_kubelet_numa_config,
      kubelet_numa_config_yaml = local.gpu_kubelet_numa_config_yaml
    })
  }
}
