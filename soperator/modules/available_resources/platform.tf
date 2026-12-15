locals {
  platforms = {
    cpu-e2         = "cpu-e2",
    cpu-d3         = "cpu-d3"
    cpu-g1         = "cpu-g1"
    gpu-h100-sxm   = "gpu-h100-sxm"
    gpu-h200-sxm   = "gpu-h200-sxm"
    gpu-b200-sxm   = "gpu-b200-sxm"
    gpu-b200-sxm-a = "gpu-b200-sxm-a"
    gpu-b300-sxm   = "gpu-b300-sxm"
    gpu-gb300      = "gpu-gb300"
  }

  cpu_platform_by_platform = {
    (local.platforms.cpu-e2)         = "amd64"
    (local.platforms.cpu-d3)         = "amd64"
    (local.platforms.cpu-g1)         = "arm64"
    (local.platforms.gpu-h100-sxm)   = "amd64"
    (local.platforms.gpu-h200-sxm)   = "amd64"
    (local.platforms.gpu-b200-sxm)   = "amd64"
    (local.platforms.gpu-b200-sxm-a) = "amd64"
    (local.platforms.gpu-b300-sxm)   = "amd64"
    (local.platforms.gpu-gb300)      = "arm64"
  }

  platform_regions = tomap({
    (local.platforms.cpu-g1) = []
    (local.platforms.cpu-e2) = [
      local.regions.eu-north1,
    ]
    (local.platforms.cpu-d3) = [
      local.regions.eu-north1,
      local.regions.eu-north2,
      local.regions.eu-west1,
      local.regions.eu-west2,
      local.regions.me-west1,
      local.regions.uk-south1,
      local.regions.us-central1,
      local.regions.us-north1,
    ]
    (local.platforms.gpu-h100-sxm) = [
      local.regions.eu-north1,
    ]
    (local.platforms.gpu-h200-sxm) = [
      local.regions.eu-north1,
      local.regions.eu-north2,
      local.regions.eu-west1,
      local.regions.us-central1,
    ]
    (local.platforms.gpu-b200-sxm) = [
      local.regions.us-central1,
    ]
    (local.platforms.gpu-b200-sxm-a) = [
      local.regions.me-west1,
    ]
    (local.platforms.gpu-b300-sxm) = [
      local.regions.eu-west2,
      local.regions.uk-south1,
      local.regions.us-north1,
    ]
    (local.platforms.gpu-gb300) = [
      local.regions.eu-north1,
    ]
  })

  # Match the image variants shipped with the recipe's Soperator release.
  cuda_versions_by_ubuntu_platform = {
    "24.04" = {
      (local.platforms.cpu-e2)         = { default = "13.0.3", allowed = ["13.0.3"] }
      (local.platforms.cpu-d3)         = { default = "13.0.3", allowed = ["13.0.3"] }
      (local.platforms.cpu-g1)         = { default = "13.0.3", allowed = ["13.0.3"] }
      (local.platforms.gpu-h100-sxm)   = { default = "13.0.3", allowed = ["13.0.3"] }
      (local.platforms.gpu-h200-sxm)   = { default = "13.0.3", allowed = ["13.0.3"] }
      (local.platforms.gpu-b200-sxm)   = { default = "13.0.3", allowed = ["13.0.3"] }
      (local.platforms.gpu-b200-sxm-a) = { default = "13.0.3", allowed = ["13.0.3"] }
      (local.platforms.gpu-b300-sxm)   = { default = "13.0.3", allowed = ["13.0.3"] }
      (local.platforms.gpu-gb300)      = { default = "13.0.3", allowed = ["13.0.3"] }
    }
    "26.04" = {
      (local.platforms.cpu-e2) = { default = "13.5.0", allowed = ["13.5.0"] }
      (local.platforms.cpu-d3) = { default = "13.5.0", allowed = ["13.5.0"] }
      (local.platforms.cpu-g1) = { default = "13.5.0", allowed = ["13.5.0"] }
    }
  }

  ubuntu_versions_by_region_platform = {
    for region in values(local.regions) : region => {
      for platform, regions in local.platform_regions :
      platform => [
        for ubuntu, platforms in local.cuda_versions_by_ubuntu_platform : ubuntu if contains(keys(platforms), platform)
      ]
      if contains(regions, region)
    }
  }
}
