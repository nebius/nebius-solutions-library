terraform {
  required_providers {
    nebius = {
      source = "nebius/nebius"
    }
  }
}

provider "nebius" {
  domain = "api.us.nebius.cloud:443"
}

locals {
  parent_id = "project-e00demo123456"
  mirror   = "https://mirror.eu.nebius.cloud/ubuntu"
}
