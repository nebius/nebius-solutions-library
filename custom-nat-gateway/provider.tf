terraform {
  required_version = ">= 1.7.0"

  required_providers {
    nebius = {
      source  = "nebius/nebius"
      version = ">= 0.6.70"
    }
  }
}
