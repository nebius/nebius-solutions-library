locals {
  supported_gpu_driver_presets_by_k8s = {
    "1.35" = {
      gpu-l40s-a     = ["cuda13.0"]
      gpu-l40s-d     = ["cuda13.0"]
      gpu-h100-sxm   = ["cuda13.0"]
      gpu-h200-sxm   = ["cuda13.0"]
      gpu-b200-sxm   = ["cuda13.0"]
      gpu-b200-sxm-a = ["cuda13.0"]
      gpu-b300-sxm   = ["cuda13.0"]
      gpu-rtx6000    = ["cuda13.0"]
      gpu-gb300      = ["cuda13.0"]
    }
    "1.36" = {
      gpu-l40s-a     = ["cuda13.0"]
      gpu-l40s-d     = ["cuda13.0"]
      gpu-h100-sxm   = ["cuda13.0"]
      gpu-h200-sxm   = ["cuda13.0"]
      gpu-b200-sxm   = ["cuda13.0"]
      gpu-b200-sxm-a = ["cuda13.0"]
      gpu-b300-sxm   = ["cuda13.0"]
      gpu-rtx6000    = ["cuda13.0"]
      gpu-rtx6000-a  = ["cuda13.0"]
      gpu-gb300      = ["cuda13.0"]
    }
    "1.37" = {
      gpu-l40s-a     = ["cuda13.0"]
      gpu-l40s-d     = ["cuda13.0"]
      gpu-h100-sxm   = ["cuda13.0"]
      gpu-h200-sxm   = ["cuda13.0"]
      gpu-b200-sxm   = ["cuda13.0"]
      gpu-b200-sxm-a = ["cuda13.0"]
      gpu-b300-sxm   = ["cuda13.0"]
      gpu-rtx6000    = ["cuda13.0"]
      gpu-rtx6000-a  = ["cuda13.0"]
      gpu-gb300      = ["cuda13.0"]
    }
  }

  supported_gpu_driver_presets = lookup(local.supported_gpu_driver_presets_by_k8s, var.k8s_version, {})

  worker_gpu_platforms_preinstalled = distinct([
    for worker in var.slurm_nodeset_workers : worker.resource.platform
    if var.use_preinstalled_gpu_drivers && startswith(worker.resource.platform, "gpu-")
  ])

  # GPU workers select the shared jail on mixed CPU/GPU clusters.
  cuda_platforms = toset([
    for worker in var.slurm_nodeset_workers : worker.resource.platform
    if !local.gpu_enabled || startswith(worker.resource.platform, "gpu-")
  ])
  cuda_policy = try(module.resources.cuda_versions_by_ubuntu_platform[var.ubuntu_version], {})
  worker_cuda_versions = {
    for platform in local.cuda_platforms : platform => coalesce(
      lookup(var.platform_cuda_versions, platform, null), local.cuda_policy[platform].default
    )
  }
  cuda_version = try(values(local.worker_cuda_versions)[0], null)

  worker_driver_versions = distinct(compact([
    for worker in var.slurm_nodeset_workers :
    startswith(worker.resource.platform, "gpu-") ? lookup(var.platform_driver_presets, worker.resource.platform, null) : null
  ]))
}

resource "terraform_data" "check_driver_presets" {
  lifecycle {
    precondition {
      condition = contains(keys(local.supported_gpu_driver_presets_by_k8s), var.k8s_version)
      error_message = format(
        "Unsupported k8s_version `%s` for preinstalled GPU image validation. Supported versions: %s",
        var.k8s_version,
        join(", ", sort(keys(local.supported_gpu_driver_presets_by_k8s)))
      )
    }

    precondition {
      condition = length(setsubtract(
        toset(local.worker_gpu_platforms_preinstalled),
        toset(keys(var.platform_driver_presets))
      )) == 0
      error_message = format(
        "Missing driver preset mapping for GPU platform(s): %s",
        join(
          ", ",
          setsubtract(
            toset(local.worker_gpu_platforms_preinstalled),
            toset(keys(var.platform_driver_presets))
          )
        )
      )
    }

    precondition {
      condition = alltrue([
        for platform in local.worker_gpu_platforms_preinstalled :
        lookup(var.platform_driver_presets, platform, null) != null
      ])
      error_message = "Preinstalled GPU workers must have a non-null driver preset for each GPU platform."
    }

    precondition {
      condition = alltrue([
        for platform in local.worker_gpu_platforms_preinstalled :
        contains(keys(local.supported_gpu_driver_presets), platform)
      ])
      error_message = format(
        "Some GPU platforms do not have preinstalled images for k8s_version `%s`: %s",
        var.k8s_version,
        join(
          ", ",
          setsubtract(
            toset(local.worker_gpu_platforms_preinstalled),
            toset(keys(local.supported_gpu_driver_presets))
          )
        )
      )
    }

    precondition {
      condition = alltrue([
        for platform in local.worker_gpu_platforms_preinstalled :
        contains(local.supported_gpu_driver_presets[platform], lookup(var.platform_driver_presets, platform, null))
      ])
      error_message = "Preinstalled GPU driver preset must match one of the supported image presets for each GPU platform."
    }

    precondition {
      condition = alltrue([
        for platform, version in local.worker_cuda_versions : contains(local.cuda_policy[platform].allowed, version)
      ])
      error_message = "CUDA selection ${jsonencode(local.worker_cuda_versions)} must use an allowed version for each worker platform on Ubuntu ${var.ubuntu_version}."
    }

    precondition {
      condition     = length(distinct(values(local.worker_cuda_versions))) <= 1
      error_message = "Worker platforms sharing the jail must resolve to one CUDA version. Selected: ${jsonencode(local.worker_cuda_versions)}."
    }

    precondition {
      condition = length(local.worker_driver_versions) <= 1
      error_message = format(
        "All worker nodesets must use the same driver preset versions. Found: %s",
        join(", ", local.worker_driver_versions)
      )
    }
  }
}
