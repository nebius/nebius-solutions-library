terraform {
  required_version = ">= 1.11.4"

  required_providers {
    nebius = {
      source  = "nebius/nebius"
      version = ">= 0.6.70"
    }
    helm = {
      source  = "hashicorp/helm"
      version = ">= 3.0"
    }
    kubernetes = {
      source = "hashicorp/kubernetes"
    }
    tls = {
      source  = "hashicorp/tls"
      version = ">= 4.0"
    }
  }
}
