terraform {
  required_version = ">= 1.12.0, < 2.0.0"

  required_providers {
    nebius = {
      source  = "nebius/nebius"
      version = "= 0.6.94"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "= 3.3.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "= 3.6.0"
    }
    kubectl = {
      source  = "gavinbunney/kubectl"
      version = "= 1.19.0"
    }
  }
}

provider "nebius" {}

provider "helm" {
  kubernetes = {
    config_path    = pathexpand(local.kubeconfig_path)
    config_context = local.settings.kube_context
  }
}

provider "kubernetes" {
  config_path    = pathexpand(local.kubeconfig_path)
  config_context = local.settings.kube_context
}

provider "kubectl" {
  config_path    = pathexpand(local.kubeconfig_path)
  config_context = local.settings.kube_context
}
