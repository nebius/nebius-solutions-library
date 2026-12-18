locals {
  resources = {
    system     = module.resources.by_platform[local.slurm_nodeset_system.resource.platform][local.slurm_nodeset_system.resource.preset]
    controller = module.resources.by_platform[local.slurm_nodeset_controller.resource.platform][local.slurm_nodeset_controller.resource.preset]
    workers    = [for worker in local.slurm_nodeset_workers : module.resources.by_platform[worker.resource.platform][worker.resource.preset]]
    login      = module.resources.by_platform[local.login_node_group.resource.platform][local.login_node_group.resource.preset]
    accounting = local.slurm_nodeset_accounting != null ? module.resources.by_platform[local.slurm_nodeset_accounting.resource.platform][local.slurm_nodeset_accounting.resource.preset] : null
    nfs        = local.slurm_nodeset_nfs != null ? module.resources.by_platform[local.slurm_nodeset_nfs.resource.platform][local.slurm_nodeset_nfs.resource.preset] : null
  }

  # Resolve CPU nodeset presets from the sizing tier when a preset is not set explicitly,
  # so a smaller cluster gets smaller controller/accounting/nfs/ system nodes instead of the fixed big-cluster presets.
  # An explicitly set preset always wins.
  slurm_nodeset_system = merge(var.slurm_nodeset_system, {
    resource = merge(var.slurm_nodeset_system.resource, {
      preset = coalesce(var.slurm_nodeset_system.resource.preset, module.sizing.node_preset.system)
    })
  })
  slurm_nodeset_controller = merge(var.slurm_nodeset_controller, {
    resource = merge(var.slurm_nodeset_controller.resource, {
      preset = coalesce(var.slurm_nodeset_controller.resource.preset, module.sizing.node_preset.controller)
    })
  })
  slurm_nodeset_accounting = var.slurm_nodeset_accounting == null ? null : merge(var.slurm_nodeset_accounting, {
    resource = merge(var.slurm_nodeset_accounting.resource, {
      preset = coalesce(var.slurm_nodeset_accounting.resource.preset, module.sizing.node_preset.accounting)
    })
  })
  slurm_nodeset_nfs = (var.nfs_in_k8s.enabled && try(var.nfs_in_k8s.spec.node_group, null) != null
    ? merge(var.nfs_in_k8s.spec.node_group, {
      size = 1
      resource = merge(var.nfs_in_k8s.spec.node_group.resource, {
        preset = coalesce(var.nfs_in_k8s.spec.node_group.resource.preset, module.sizing.node_preset.nfs)
      })
    })
    : null
  )

  # keep in sync with helm chart
  # https://github.com/nebius/soperator/blob/main/helm/storageclasses/templates/storageclasses.yaml#L4
  storage_class_prefix = "compute-csi"

  slurm_cluster_name = "soperator"
  flux_namespace     = "flux-system"
  k8s_cluster_name   = format("soperator-%s", var.company_name)

  gb300_platform              = "gpu-gb300"
  gb300_nodes_per_nodegroup   = 18
  nvl_instance_group_size     = 18
  default_nodes_per_nodegroup = 100
  gpu_enabled                 = anytrue([for nodeset in var.slurm_nodeset_workers : startswith(nodeset.resource.platform, "gpu-")])
  gb300_enabled               = anytrue([for nodeset in var.slurm_nodeset_workers : nodeset.resource.platform == local.gb300_platform])
  local_nvme_default_enabled_platforms = toset([
    local.gb300_platform,
  ])

  login_platform = coalesce(var.slurm_nodeset_login.resource.platform, local.gb300_enabled ? "cpu-g1" : "cpu-d3")

  # GB300 login pods stay on workers until the login platform is offered in the
  # region; an explicit true/false overrides this.
  login_on_worker_nodes = coalesce(
    var.slurm_login_on_worker_nodes,
    local.gb300_enabled && !contains(try(module.resources.platform_regions[local.login_platform], []), var.region),
  )
  login_node_group = merge(var.slurm_nodeset_login, {
    node_group_enabled = local.login_on_worker_nodes ? false : var.slurm_nodeset_login.node_group_enabled
    resource = {
      platform = local.login_platform
      preset   = coalesce(var.slurm_nodeset_login.resource.preset, local.gb300_enabled ? "32vcpu-192gb" : "16vcpu-64gb")
    }
  })

  cluster_platforms = toset(concat(
    [var.slurm_nodeset_system.resource.platform, var.slurm_nodeset_controller.resource.platform],
    var.slurm_nodeset_workers[*].resource.platform,
    local.login_node_group.node_group_enabled ? [local.login_platform] : [],
    var.accounting_enabled ? var.slurm_nodeset_accounting[*].resource.platform : [],
    local.slurm_nodeset_nfs[*].resource.platform,
  ))

  # Pull the jail image on a node matching the workers' binary architecture.
  # x86 clusters retain their historical system-node placement.
  populate_jail_node_filter_name = local.login_on_worker_nodes ? "worker" : contains(local.slurm_worker_cpu_platforms, "arm64") ? "login" : "system"

  # Apply platform-specific local NVMe defaults while preserving explicit
  # true/false overrides from slurm_nodeset_workers.
  slurm_nodeset_workers_with_defaults = [
    for nodeset in var.slurm_nodeset_workers : merge(nodeset, {
      local_nvme = merge(nodeset.local_nvme, {
        enabled = coalesce(
          nodeset.local_nvme.enabled,
          contains(local.local_nvme_default_enabled_platforms, nodeset.resource.platform),
        )
      })
      auto_resume = coalesce(nodeset.auto_resume, var.slurm_nodeset_auto_resume)
      # GB300 workers are fixed-size rack groups; an explicit enabled = true is
      # rejected by variable validation, so null resolves to false for GB300.
      autoscaling = merge(nodeset.autoscaling, {
        enabled = coalesce(
          nodeset.autoscaling.enabled,
          nodeset.resource.platform != local.gb300_platform,
        )
      })
    })
  ]

  # Normalize user-facing worker nodesets into the internal nodeset list used
  # by both mk8s node groups and Slurm NodeSets. GB300 is rack-addressed, so one
  # input nodeset expands into 18-node rack chunks named <name>-rack<rack>.
  # Example: { name = "worker", platform = "gpu-gb300", size = 36 } becomes
  # [{ name = "worker-rack0", size = 18 }, { name = "worker-rack1", size = 18 }].
  # Non-production partial racks keep their requested size, for example size = 10
  # becomes [{ name = "worker-rack0", size = 10 }]. Size = 0 keeps a
  # zero-replica rack nodeset so Terraform can downscale the generated node
  # groups while the Slurm NodeSet remains addressable.
  # aggregate_slurm_nodesets lists the aggregate Slurm NodeSets a generated NodeSet
  # joins: user-defined ones and, for GB300, the input name, e.g. "worker" for both
  # racks above.
  slurm_nodeset_workers = flatten([
    for nodeset in local.slurm_nodeset_workers_with_defaults :
    nodeset.resource.platform == local.gb300_platform ? [
      for rack in range(max(1, ceil(nodeset.size / local.gb300_nodes_per_nodegroup))) : merge(nodeset, {
        name = format(
          "%s-rack%d",
          nodeset.name,
          rack,
        )
        aggregate_slurm_nodesets = distinct(concat([nodeset.name], nodeset.aggregate_slurm_nodesets))
        size                     = min(local.gb300_nodes_per_nodegroup, nodeset.size - rack * local.gb300_nodes_per_nodegroup)
        nodes_per_nodegroup      = local.gb300_nodes_per_nodegroup
      })
      ] : [merge(nodeset, {
        nodes_per_nodegroup = local.default_nodes_per_nodegroup
    })]
  ])

  # Slurm NodeSets for complete GB300 racks have identical configuration. Keep
  # the expanded list above for Mk8s resources and describe complete rack ranges
  # separately so the Helm values do not duplicate the same configuration.
  slurm_nodeset_worker_ranges = [
    for nodeset in local.slurm_nodeset_workers_with_defaults : {
      name          = nodeset.name
      suffix        = "-rack"
      first_ordinal = 0
      last_ordinal  = floor(nodeset.size / local.gb300_nodes_per_nodegroup) - 1
    }
    if nodeset.resource.platform == local.gb300_platform && floor(nodeset.size / local.gb300_nodes_per_nodegroup) > 0
  ]

  # Generated Slurm NodeSet name -> compute platform. The partition topology validations
  # in variables.tf need to map a partition member back to the platform of the worker
  # nodeset it was generated from.
  nodeset_platform = {
    for nodeset in local.slurm_nodeset_workers : nodeset.name => nodeset.resource.platform
  }

  # Slurm NodeSet name a partition can reference -> generated Slurm NodeSets it contains.
  # Generated names refer to themselves; aggregate names to every generated NodeSet joining
  # them. Example: GB300 worker "worker" with 2 racks gives
  # { "worker-rack0" = ["worker-rack0"], "worker-rack1" = ["worker-rack1"],
  #   "worker" = ["worker-rack0", "worker-rack1"] }.
  # Generated names are merged last, as Soperator prefers a NodeSet to an aggregate of the same name.
  slurm_nodeset_ref_members = merge(
    {
      for aggregate in distinct(flatten(local.slurm_nodeset_workers[*].aggregate_slurm_nodesets)) :
      aggregate => [
        for nodeset in local.slurm_nodeset_workers : nodeset.name
        if contains(nodeset.aggregate_slurm_nodesets, aggregate)
      ]
    },
    { for nodeset in local.slurm_nodeset_workers : nodeset.name => [nodeset.name] },
  )

  # NVMe device capacities are supplied in decimal GB because that is how the
  # hardware is advertised. Convert the per-nodeset total to GiB before using
  # it in Kubernetes resource quantities.
  local_nvme_capacity_gibibytes = [
    for worker in local.slurm_nodeset_workers : provider::units::to_gib(
      coalesce(worker.local_nvme.device_count, 0) *
      coalesce(worker.local_nvme.device_capacity_gigabytes, 0) *
      1000000000
    )
  ]

  # Reserve an additional five percentage points of raw capacity for the ext4
  # filesystem used by MK8s-managed local NVMe storage.
  local_nvme_ephemeral_storage_reserve_coefficient = 0.05

  # Kubelet ephemeral storage uses the local NVMe array when enabled and the
  # boot disk otherwise. Apply the Kubernetes capacity coefficient and fixed
  # reserve in either case, plus login reserves only during worker colocation.
  worker_ephemeral_storage_capacity_gibibytes = [
    for i, worker in local.slurm_nodeset_workers : floor(
      (worker.local_nvme.enabled
        ? local.local_nvme_capacity_gibibytes[i]
        : worker.boot_disk.size_gibibytes
      ) * module.resources.k8s_ephemeral_storage_coefficient
      -(worker.local_nvme.enabled ? local.local_nvme_capacity_gibibytes[i] * local.local_nvme_ephemeral_storage_reserve_coefficient : 0)
      -module.resources.k8s_ephemeral_storage_reserve.gibibytes
      -(local.login_on_worker_nodes && worker.resource.platform == local.gb300_platform ? var.gb300_login_pod_worker_reserve.ephemeral_storage_gibibytes : 0)
    )
  ]

  # Terraform creates at most one topology of each supported type. Additional
  # custom topologies can only be supplied through Helm values overrides.
  #
  # The cluster-default topology drives Slurm node ranking (TopologyParam=BlockAsNodeRank,SwitchAsNodeRank)
  # and serves partitions without an explicit topology.
  # Pick the most specific topology the configured NodeSets support:
  # - block-nvl72 when any GB300 NodeSet exists,
  # - tree-ib for other GPU NodeSets,
  # - flat for CPU-only clusters.
  # gb300_enabled implies gpu_enabled, so exactly one topology is the default.
  slurm_named_topologies = concat(
    [{
      name            = "flat"
      cluster_default = !local.gpu_enabled
      type            = "flat"
      block_sizes     = []
      nodeset_refs    = ["ALL"]
    }],
    local.gpu_enabled ? [{
      name            = "tree-ib"
      cluster_default = !local.gb300_enabled
      type            = "tree"
      block_sizes     = []
      nodeset_refs    = ["ALL"]
    }] : [],
    local.gb300_enabled ? [{
      name            = "block-nvl72"
      cluster_default = true
      type            = "block"
      block_sizes     = [coalesce(var.slurm_topology_block_size, local.gb300_nodes_per_nodegroup)]
      # Aggregate Slurm NodeSet names, so the topology follows racks being added or removed.
      nodeset_refs = [
        for nodeset in local.slurm_nodeset_workers_with_defaults : nodeset.name
        if nodeset.resource.platform == local.gb300_platform
      ]
    }] : [],
  )

  backups_enabled = (var.backups_enabled == "force_enable" ||
  (var.backups_enabled == "auto" && local.filesystem_jail_calculated_size_gibibytes < 12 * 1024))

  # Legacy node_group_workers for old-style deployments (without nodesets).
  # Splits each normalized nodeset into mk8s node group chunks.
  # Example: size = 250 and nodes_per_nodegroup = 100 produces sizes [100, 100, 50].
  node_group_workers = flatten([for i, nodeset in local.slurm_nodeset_workers : [
    for subset in range(ceil(nodeset.size / nodeset.nodes_per_nodegroup)) : {
      size                    = min(nodeset.nodes_per_nodegroup, nodeset.size - subset * nodeset.nodes_per_nodegroup)
      max_unavailable_percent = 50
      max_surge_percent       = null
      drain_timeout           = nodeset.drain_timeout
      resource                = nodeset.resource
      boot_disk               = nodeset.boot_disk
      gpu_cluster             = nodeset.gpu_cluster
      nodeset_index           = i
      subset_index            = subset
      preemptible             = nodeset.preemptible
    }
  ]])

  # V2 node_group_workers for new-style deployments (with nodesets)
  # Non-GB300 workers keep autoscaling and split into nodes_per_nodegroup chunks.
  # GB300 workers are fixed generated rack-sized groups because NVLink instance
  # groups are rack-scoped. Example: non-GB300 size = 128 becomes worker-0 size
  # 100 and worker-1 size 28; GB300 worker-rack0 stays size/min/max
  # equal to its normalized rack size with autoscaling off.
  node_group_workers_v2 = flatten([for i, nodeset in local.slurm_nodeset_workers : [
    for subset in range(ceil(nodeset.size / nodeset.nodes_per_nodegroup)) : {
      name            = nodeset.name
      node_group_name = nodeset.resource.platform == local.gb300_platform ? nodeset.name : join("-", [nodeset.name, subset])
      size            = nodeset.resource.platform == local.gb300_platform ? nodeset.size : min(nodeset.nodes_per_nodegroup, nodeset.size - subset * nodeset.nodes_per_nodegroup)
      min_size = nodeset.resource.platform == local.gb300_platform ? nodeset.size : (
        nodeset.autoscaling.enabled && nodeset.autoscaling.min_size != null
        # Fill autoscaling min_size left to right. Example: min_size = 120 over
        # 100-node chunks gives per-node-group min sizes [100, 20, 0].
        ? min(nodeset.nodes_per_nodegroup, max(0, nodeset.autoscaling.min_size - subset * nodeset.nodes_per_nodegroup))
        : min(nodeset.nodes_per_nodegroup, nodeset.size - subset * nodeset.nodes_per_nodegroup) # min=max
      )
      max_size               = nodeset.resource.platform == local.gb300_platform ? nodeset.size : max(1, min(nodeset.nodes_per_nodegroup, nodeset.size - subset * nodeset.nodes_per_nodegroup))
      autoscaling            = nodeset.autoscaling.enabled # Always false for GB300, see slurm_nodeset_workers_with_defaults.
      drain_timeout          = nodeset.drain_timeout
      resource               = nodeset.resource
      boot_disk              = nodeset.boot_disk
      gpu_cluster            = nodeset.gpu_cluster
      nodeset_index          = i
      subset_index           = subset
      preemptible            = nodeset.preemptible
      reservation_policy     = nodeset.reservation_policy
      nvlink                 = nodeset.nvlink
      extra_labels           = nodeset.extra_labels
      placement_policy_nodes = nodeset.placement_policy_nodes
      max_pods               = nodeset.max_pods
      local_nvme             = nodeset.local_nvme
    }
  ]])

  # Key by final mk8s node group name so NVLink resources can be created and
  # looked up with the same identifier.
  node_group_workers_v2_by_key = {
    for worker in local.node_group_workers_v2 :
    worker.node_group_name => worker
  }
}

resource "terraform_data" "check_variables" {
  depends_on = [
    terraform_data.check_slurm_nodeset,
    terraform_data.check_slurm_nodeset_accounting,
    terraform_data.check_slurm_worker_cpu_platform,
    terraform_data.check_nfs,
    terraform_data.check_nfs_exclusivity,
    terraform_data.check_nfs_sustainability,
    terraform_data.check_jail_submount_paths,
    terraform_data.check_weka_count,
    terraform_data.check_resource_presets_for_weka,
    terraform_data.check_local_nvme,
  ]
}

# Resolve the sizing tier used to default the CPU nodeset presets above
# (see modules/sizing_tier).
module "sizing" {
  source = "../../modules/sizing_tier"

  worker_count         = length(local.slurm_nodeset_workers) > 0 ? sum([for w in local.slurm_nodeset_workers : w.size]) : 0
  sizing_tier_override = var.sizing_tier_override
}

module "filesystem" {
  source = "../../modules/filesystem"

  depends_on = [
    terraform_data.check_variables,
  ]

  iam_project_id = data.nebius_iam_v2_project.this.id

  k8s_cluster_name = local.k8s_cluster_name

  controller_spool = var.filestore_controller_spool != null ? {
    spec = var.filestore_controller_spool.spec != null ? {
      size_gibibytes       = var.filestore_controller_spool.spec.size_gibibytes
      block_size_kibibytes = var.filestore_controller_spool.spec.block_size_kibibytes
      forbid_deletion      = var.filestore_controller_spool.spec.forbid_deletion
    } : null
    existing = var.filestore_controller_spool.existing != null ? {
      id = var.filestore_controller_spool.existing.id
    } : null
  } : null

  accounting = var.accounting_enabled && var.filestore_accounting != null ? {
    spec = var.filestore_accounting.spec != null ? {
      size_gibibytes       = var.filestore_accounting.spec.size_gibibytes
      block_size_kibibytes = var.filestore_accounting.spec.block_size_kibibytes
      forbid_deletion      = var.filestore_accounting.spec.forbid_deletion
    } : null
    existing = var.filestore_accounting.existing != null ? {
      id = var.filestore_accounting.existing.id
    } : null
  } : null

  jail = {
    spec = var.filesystem_jail.spec != null ? {
      type                 = var.filesystem_jail.spec.type
      size_gibibytes       = var.filesystem_jail.spec.size_gibibytes
      block_size_kibibytes = var.filesystem_jail.spec.block_size_kibibytes
      forbid_deletion      = var.filesystem_jail.spec.forbid_deletion
    } : null
    existing = var.filesystem_jail.existing != null ? {
      id = var.filesystem_jail.existing.id
    } : null
  }

  jail_submounts = [for submount in var.filesystem_jail_submounts : {
    name = submount.name
    spec = submount.spec != null ? {
      type                 = submount.spec.type
      size_gibibytes       = submount.spec.size_gibibytes
      block_size_kibibytes = submount.spec.block_size_kibibytes
      forbid_deletion      = submount.spec.forbid_deletion
    } : null
    existing = submount.existing != null ? {
      id = submount.existing.id
    } : null
  }]

  providers = {
    nebius = nebius
    units  = units
  }
}

moved {
  from = module.filestore
  to   = module.filesystem
}

module "nfs-server" {
  count = var.nfs.enabled ? 1 : 0

  source = "../../../modules/nfs-server"

  parent_id = data.nebius_iam_v2_project.this.id
  subnet_id = data.nebius_vpc_v1_subnet.this.id

  platform      = var.nfs.spec.resource.platform
  preset        = var.nfs.spec.resource.preset
  instance_name = "${local.k8s_cluster_name}-nfs-server"

  nfs_disk_name_suffix = local.k8s_cluster_name
  nfs_ip_range         = data.nebius_vpc_v1_subnet.this.status.ipv4_private_cidrs[0]
  nfs_size             = provider::units::from_gib(var.nfs.spec.size_gibibytes)
  nfs_path             = "/nfs"

  ssh_user_name   = "soperator"
  ssh_public_keys = var.slurm_login_ssh_root_public_keys

  public_ip = var.nfs.spec.public_ip

}

module "cleanup" {
  source = "../../modules/cleanup"

  iam_project_id = var.iam_project_id
}

module "k8s_cleanup" {
  source = "../../modules/k8s_cleanup"

  k8s_cluster_context = module.k8s.cluster_context
  k8s_cluster_id      = module.k8s.cluster_id

  depends_on = [
    module.k8s,
  ]
}

resource "nebius_compute_v1_nvl_instance_group" "worker" {
  for_each = {
    for key, worker in local.node_group_workers_v2_by_key :
    key => worker
    if try(worker.nvlink.enabled == true, false)
  }

  parent_id = var.iam_project_id
  size      = local.nvl_instance_group_size
  name      = "${local.k8s_cluster_name}-${each.value.node_group_name}"
  type      = each.value.nvlink.type
}

module "k8s" {
  depends_on = [
    module.filesystem,
    module.nfs-server,
    module.cleanup,
    terraform_data.check_slurm_nodeset_accounting,
    terraform_data.check_slurm_nodeset,
    terraform_data.check_slurm_worker_cpu_platform,
    terraform_data.check_resource_presets_for_weka,
  ]

  source = "../../modules/k8s"

  iam_project_id  = data.nebius_iam_v2_project.this.id
  vpc_subnet_id   = data.nebius_vpc_v1_subnet.this.id
  login_public_ip = var.slurm_login_public_ip

  k8s_version                  = var.k8s_version
  node_group_version           = var.node_group_version
  name                         = local.k8s_cluster_name
  company_name                 = var.company_name
  platform_driver_presets      = var.platform_driver_presets
  use_preinstalled_gpu_drivers = var.use_preinstalled_gpu_drivers

  node_group_system     = local.slurm_nodeset_system
  node_group_controller = local.slurm_nodeset_controller
  node_group_workers    = local.node_group_workers
  node_group_workers_v2 = [
    for worker in local.node_group_workers_v2 : merge(worker, {
      nvl_instance_group_id = try(nebius_compute_v1_nvl_instance_group.worker[worker.node_group_name].id, "")
    })
  ]
  node_group_login = local.login_node_group
  node_group_accounting = {
    enabled = var.accounting_enabled
    spec    = local.slurm_nodeset_accounting
  }
  node_group_nfs = {
    enabled = local.slurm_nodeset_nfs != null
    spec    = local.slurm_nodeset_nfs
  }

  filestores = {
    controller_spool = module.filesystem.controller_spool != null ? {
      id        = module.filesystem.controller_spool.id
      mount_tag = module.filesystem.controller_spool.mount_tag
    } : null
    jail = {
      id        = module.filesystem.jail.id
      mount_tag = module.filesystem.jail.mount_tag
    }
    jail_submounts = [for key, submount in module.filesystem.jail_submounts : {
      id        = submount.id
      mount_tag = submount.mount_tag
    }]
    accounting = var.accounting_enabled && module.filesystem.accounting != null ? {
      id        = module.filesystem.accounting.id
      mount_tag = module.filesystem.accounting.mount_tag
    } : null
  }

  node_ssh_access_users        = var.k8s_cluster_node_ssh_access_users
  node_ssh_access_public_ip    = var.k8s_cluster_node_ssh_access_public_ip
  nvidia_config_lines          = var.nvidia_config_lines
  use_default_apparmor_profile = var.use_default_apparmor_profile

  providers = {
    nebius = nebius
    units  = units
  }
}

module "nvidia_operator_network" {
  count = module.k8s.gpu_involved && !var.use_preinstalled_gpu_drivers ? 1 : 0

  depends_on = [
    module.k8s
  ]

  source = "../../../modules/network-operator"

  cluster_id = module.k8s.cluster_id
  parent_id  = data.nebius_iam_v2_project.this.id

}

module "nvidia_operator_gpu" {
  count = module.k8s.gpu_involved && !var.use_preinstalled_gpu_drivers ? 1 : 0

  depends_on = [
    module.nvidia_operator_network
  ]

  source = "../../../modules/gpu-operator"

  cluster_id = module.k8s.cluster_id
  parent_id  = data.nebius_iam_v2_project.this.id

  enable_dcgm_exporter        = var.dcgm_exporter_enabled == false && var.telemetry_enabled
  enable_dcgm_service_monitor = var.dcgm_exporter_enabled == false && var.telemetry_enabled && var.prometheus_crds_enabled
  relabel_dcgm_exporter       = var.telemetry_enabled

}

module "o11y" {
  count = var.public_o11y_enabled ? 1 : 0

  depends_on = [
    module.k8s,
    module.fluxcd,
  ]

  source = "../../modules/o11y"

  iam_project_id              = var.iam_project_id
  o11y_iam_tenant_id          = var.o11y_iam_tenant_id
  o11y_profile                = var.o11y_profile
  region                      = var.region
  allow_o11y_region_migration = var.allow_o11y_region_migration
  k8s_cluster_context         = module.k8s.cluster_context
  company_name                = var.company_name
}

module "slurm" {
  depends_on = [
    terraform_data.check_driver_presets,
    module.k8s,
    module.o11y,
    module.fluxcd,
    module.backups,
    # Forces destroy order slurm -> backups_store.cleanup_bucket -> bucket, so
    # Slurm backup workloads stop writing before the bucket is emptied. Without
    # this the cleanup ran in parallel with Slurm teardown and restic kept
    # writing to the bucket during aws s3 rm, causing BucketNotEmpty. See
    # SCHED-1401.
    module.backups_store,
  ]

  source = "../../modules/slurm"

  active_checks_scope = var.active_checks_scope

  region              = var.region
  iam_tenant_id       = var.iam_tenant_id
  iam_project_id      = var.iam_project_id
  cluster_name        = var.company_name
  name                = local.slurm_cluster_name
  k8s_cluster_context = module.k8s.cluster_context
  k8s_cluster_id      = module.k8s.cluster_id

  operator_version = var.slurm_operator_version
  operator_stable  = var.slurm_operator_stable

  maintenance                    = var.maintenance
  maintenance_ignore_node_groups = var.maintenance_ignore_node_groups

  kube_state_metrics_max_scrape_size        = var.kube_state_metrics_max_scrape_size
  opentelemetry_batch                       = var.opentelemetry_batch
  opentelemetry_sending_queue               = var.opentelemetry_sending_queue
  opentelemetry_delete_jail_logs_after_read = var.opentelemetry_delete_jail_logs_after_read
  opentelemetry_delete_jail_logs_min_age    = var.opentelemetry_delete_jail_logs_min_age

  use_preinstalled_gpu_drivers      = var.use_preinstalled_gpu_drivers
  ubuntu_version                    = var.ubuntu_version
  cuda_version                      = local.cuda_version
  controller_state_on_filestore     = var.controller_state_on_filestore
  accounting_storage_size_gibibytes = var.accounting_storage_size_gibibytes

  node_count = {
    controller = local.slurm_nodeset_controller.size
    worker     = [for workers in local.slurm_nodeset_workers : workers.size]
    login      = var.slurm_nodeset_login.size
  }
  login_autoscaling = var.slurm_nodeset_login.autoscaling

  login_image_storage = {
    enabled = var.slurm_login_image_disk.enabled
    spec = var.slurm_login_image_disk.enabled ? {
      size_gibibytes     = var.slurm_login_image_disk.spec.size_gibibytes
      filesystem_type    = var.slurm_login_image_disk.spec.filesystem_type
      storage_class_name = replace("${local.storage_class_prefix}-${lower(var.slurm_login_image_disk.spec.disk_type)}-${lower(var.slurm_login_image_disk.spec.filesystem_type)}", "_", "-")
    } : null
  }
  login_user_isolation_enabled = var.slurm_login_user_isolation_enabled
  pam_slurm_adopt              = var.pam_slurm_adopt

  # Resolved tier (auto-derived from the worker count unless var.sizing_tier_override forces it).
  sizing_tier_override = module.sizing.sizing_tier
  # Per-component overrides on top of the tier (merged inside the module's size dispatch).
  component_overrides = var.component_overrides

  # Available capacity of the node VMs backing each Slurm nodeset (preset minus k8s reserves).
  node_capacity = {
    system = {
      cpu_cores        = local.resources.system.cpu_cores
      memory_gibibytes = local.resources.system.memory_gibibytes
      ephemeral_storage_gibibytes = floor(
        local.slurm_nodeset_system.boot_disk.size_gibibytes * module.resources.k8s_ephemeral_storage_coefficient
        -module.resources.k8s_ephemeral_storage_reserve.gibibytes
      )
    }
    controller = {
      cpu_cores        = local.resources.controller.cpu_cores
      memory_gibibytes = floor(local.resources.controller.memory_gibibytes)
      ephemeral_storage_gibibytes = floor(
        local.slurm_nodeset_controller.boot_disk.size_gibibytes * module.resources.k8s_ephemeral_storage_coefficient
        -module.resources.k8s_ephemeral_storage_reserve.gibibytes
      )
    }
    worker = [for i, worker in local.slurm_nodeset_workers :
      {
        cpu_cores = local.resources.workers[i].cpu_cores - (
          local.login_on_worker_nodes && worker.resource.platform == local.gb300_platform ? var.gb300_login_pod_worker_reserve.cpu_cores : 0
        )
        memory_gibibytes = floor(local.resources.workers[i].memory_gibibytes) - (
          local.login_on_worker_nodes && worker.resource.platform == local.gb300_platform ? var.gb300_login_pod_worker_reserve.memory_gibibytes : 0
        )
        ephemeral_storage_gibibytes = local.worker_ephemeral_storage_capacity_gibibytes[i]
        gpus                        = local.resources.workers[i].gpus
      }
    ]
    login = local.login_on_worker_nodes ? var.gb300_login_pod_worker_reserve : {
      cpu_cores        = local.resources.login.cpu_cores
      memory_gibibytes = floor(local.resources.login.memory_gibibytes)
      ephemeral_storage_gibibytes = floor(
        local.login_node_group.boot_disk.size_gibibytes * module.resources.k8s_ephemeral_storage_coefficient
        -module.resources.k8s_ephemeral_storage_reserve.gibibytes
      )
    }
    accounting = var.accounting_enabled ? {
      cpu_cores        = local.resources.accounting.cpu_cores
      memory_gibibytes = floor(local.resources.accounting.memory_gibibytes)
      ephemeral_storage_gibibytes = floor(
        local.slurm_nodeset_accounting.boot_disk.size_gibibytes * module.resources.k8s_ephemeral_storage_coefficient
        -module.resources.k8s_ephemeral_storage_reserve.gibibytes
      )
    } : null
    nfs = local.slurm_nodeset_nfs != null ? {
      cpu_cores        = local.resources.nfs.cpu_cores
      memory_gibibytes = floor(local.resources.nfs.memory_gibibytes)
    } : null
  }

  filestores = {
    controller_spool = module.filesystem.controller_spool != null ? {
      size_gibibytes = module.filesystem.controller_spool.size_gibibytes
      device         = module.filesystem.controller_spool.mount_tag
    } : null
    jail = {
      size_gibibytes = module.filesystem.jail.size_gibibytes
      device         = module.filesystem.jail.mount_tag
    }
    jail_submounts = [for submount in var.filesystem_jail_submounts : {
      name           = submount.name
      size_gibibytes = module.filesystem.jail_submounts[submount.name].size_gibibytes
      device         = module.filesystem.jail_submounts[submount.name].mount_tag
      mount_path     = submount.mount_path
    }]
    accounting = var.accounting_enabled && module.filesystem.accounting != null ? {
      size_gibibytes = module.filesystem.accounting.size_gibibytes
      device         = module.filesystem.accounting.mount_tag
    } : null
  }
  nfs = {
    enabled    = var.nfs.enabled
    path       = var.nfs.enabled ? module.nfs-server[0].nfs_export_path : null
    host       = var.nfs.enabled ? module.nfs-server[0].nfs_server_internal_ip : null
    mount_path = var.nfs.enabled ? var.nfs.spec.mount_path : null
  }

  nfs_in_k8s = {
    enabled        = var.nfs_in_k8s.enabled
    size_gibibytes = var.nfs_in_k8s.enabled ? var.nfs_in_k8s.spec.size_gibibytes : null
    storage_class  = var.nfs_in_k8s.enabled ? replace("compute-csi-${lower(var.nfs_in_k8s.spec.disk_type)}-${lower(var.nfs_in_k8s.spec.filesystem_type)}", "_", "-") : null
    threads        = var.nfs_in_k8s.enabled ? var.nfs_in_k8s.spec.threads : null
  }
  nfs_node_group_enabled = local.slurm_nodeset_nfs != null

  exporter_enabled                = var.slurm_exporter_enabled
  exporter_max_collector_inflight = var.slurm_exporter_max_collector_inflight
  rest_enabled                    = var.slurm_rest_enabled
  accounting_enabled              = var.accounting_enabled
  telemetry_enabled               = var.telemetry_enabled
  prometheus_crds_enabled         = var.prometheus_crds_enabled
  dcgm_exporter_enabled           = var.dcgm_exporter_enabled
  public_o11y_enabled             = var.public_o11y_enabled
  soperator_notifier              = var.soperator_notifier
  nccl_inspector_profiling        = var.nccl_inspector_profiling

  backups_enabled = local.backups_enabled
  backups_config = {
    secret_name    = local.backups_enabled ? module.backups[0].secret_name : null
    password       = var.backups_password
    schedule       = var.backups_schedule
    prune_schedule = var.backups_prune_schedule
    retention      = var.backups_retention
    storage = {
      bucket : local.backups_enabled ? module.backups_store[0].name : null,
      endpoint : local.backups_enabled ? module.backups_store[0].endpoint : null,
      bucket_id : local.backups_enabled ? module.backups_store[0].bucket_id : null
    }
  }

  slurmdbd_config         = var.slurmdbd_config
  slurm_accounting_config = var.slurm_accounting_config

  use_default_apparmor_profile    = var.use_default_apparmor_profile
  worker_sshd_config_map_ref_name = var.slurm_worker_sshd_config_map_ref_name
  login_on_worker_nodes           = local.login_on_worker_nodes
  populate_jail_node_filter_name  = local.populate_jail_node_filter_name
  wait_for_nvidia_persistenced    = var.slurm_wait_for_nvidia_persistenced
  slurm_custom_config_override    = var.slurm_custom_config_override
  slurm_partition_config_type     = var.slurm_partition_config_type
  slurm_partition_raw_config      = var.slurm_partition_raw_config
  slurm_health_check_config       = var.slurm_health_check_config

  enroot_direct_squashfs_enabled = var.enroot_direct_squashfs_enabled

  slurm_nodesets_partitions = [for partition in var.slurm_nodesets_partitions : {
    name         = partition.name
    is_all       = partition.is_all
    nodeset_refs = partition.slurm_nodeset_refs
    topology     = partition.topology
    config       = partition.config
  }]
  worker_nodesets = [for nodeset in local.slurm_nodeset_workers : {
    name                     = nodeset.name
    aggregate_slurm_nodesets = nodeset.aggregate_slurm_nodesets
    platform                 = nodeset.resource.platform
    replicas                 = nodeset.size
    max_unavailable          = "500"
    rolling_update_strategy  = nodeset.rolling_update_strategy
    features = concat(
      [
        provider::string-functions::snake_case(nodeset.resource.platform),
        provider::string-functions::snake_case(nodeset.boot_disk.type),
      ],
      nodeset.features != null ? nodeset.features : []
    )
    cpu_topology                             = module.resources.cpu_topology_by_platform[nodeset.resource.platform][nodeset.resource.preset]
    gres_name                                = lookup(module.resources.gres_name_by_platform, nodeset.resource.platform, null)
    gres_config                              = lookup(module.resources.gres_config_by_platform, nodeset.resource.platform, null)
    auto_resume                              = nodeset.auto_resume
    auto_suspend_seconds                     = nodeset.auto_suspend_seconds
    create_partition                         = nodeset.create_partition != null ? nodeset.create_partition : false
    partition_topology                       = nodeset.resource.platform == local.gb300_platform ? "block-nvl72" : startswith(nodeset.resource.platform, "gpu-") ? "tree-ib" : "flat"
    ephemeral_nodes                          = nodeset.ephemeral_nodes
    persistent_volume_claim_retention_policy = nodeset.persistent_volume_claim_retention_policy
    initial_number_ephemeral_nodes           = nodeset.initial_number_ephemeral_nodes
    local_nvme                               = nodeset.local_nvme
    node_local_jail_submounts = [for sm in nodeset.node_local_jail_submounts : {
      name               = sm.name
      mount_path         = sm.mount_path
      size_gibibytes     = sm.size_gibibytes
      disk_type          = sm.disk_type
      filesystem_type    = sm.filesystem_type
      storage_class_name = replace("${local.storage_class_prefix}-${lower(sm.disk_type)}-${lower(sm.filesystem_type)}", "_", "-")
    }]
    node_local_image_storage = {
      enabled = nodeset.node_local_image_disk.enabled
      spec = nodeset.node_local_image_disk.enabled ? {
        size_gibibytes     = nodeset.node_local_image_disk.spec.size_gibibytes
        filesystem_type    = nodeset.node_local_image_disk.spec.filesystem_type
        storage_class_name = replace("${local.storage_class_prefix}-${lower(nodeset.node_local_image_disk.spec.disk_type)}-${lower(nodeset.node_local_image_disk.spec.filesystem_type)}", "_", "-")
      } : null
    }
    topology = {
      fabric = nodeset.gpu_cluster != null ? module.k8s.gpu_cluster_id_by_fabric[nodeset.gpu_cluster.infiniband_fabric] : "root"
    }
  }]

  worker_nodeset_ranges = local.slurm_nodeset_worker_ranges

  topology = {
    topologies = local.slurm_named_topologies
  }

  login_allocation_id              = module.k8s.static_ip_allocation_id
  login_public_ip                  = var.slurm_login_public_ip
  tailscale_enabled                = var.tailscale_enabled
  login_sshd_config_map_ref_name   = var.slurm_login_sshd_config_map_ref_name
  sssd_conf_secret_ref_name        = var.slurm_sssd_conf_secret_ref_name
  sssd_ldap_ca_config_map_ref_name = var.slurm_sssd_ldap_ca_config_map_ref_name
  sssd_enabled                     = var.slurm_sssd_enabled
  login_ssh_root_public_keys       = var.slurm_login_ssh_root_public_keys

  flux_namespace = local.flux_namespace

  providers = {
    helm       = helm
    kubernetes = kubernetes
  }
}

module "login_script" {
  depends_on = [
    module.slurm
  ]

  source = "../../modules/login"

  slurm_cluster_name = local.slurm_cluster_name

  k8s_cluster_context = module.k8s.cluster_context

  providers = {
    kubernetes = kubernetes
  }
}

module "backups_store" {
  count = local.backups_enabled ? 1 : 0

  source = "../../modules/backups_store"

  iam_project_id = var.iam_project_id
  instance_name  = local.k8s_cluster_name

  cleanup_bucket_on_destroy = var.cleanup_bucket_on_destroy

  depends_on = [
    module.k8s,
    module.fluxcd,
  ]
}

module "backups" {
  count = local.backups_enabled ? 1 : 0

  source = "../../modules/backups"

  k8s_cluster_context = module.k8s.cluster_context
  k8s_cluster_id      = module.k8s.cluster_id

  iam_project_id      = var.iam_project_id
  instance_name       = local.k8s_cluster_name
  soperator_namespace = local.slurm_cluster_name
  backups_password    = var.backups_password
  backups_bucket_id   = module.backups_store[0].bucket_id

  providers = {
    nebius = nebius
  }

  depends_on = [
    module.k8s,
  ]
}

module "fluxcd" {
  depends_on = [
    module.k8s,
  ]
  source              = "../../modules/fluxcd"
  k8s_cluster_context = module.k8s.cluster_context
}
