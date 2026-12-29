terraform {
  required_version = ">= 1.12.0"

  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = "= 3.3.0"
    }
    kubectl = {
      source  = "gavinbunney/kubectl"
      version = "= 1.19.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "= 3.6.0"
    }
  }
}

provider "helm" {
  kubernetes = {
    config_path    = pathexpand(local.settings.kubeconfig_path)
    config_context = local.settings.kube_context
  }
}

provider "kubectl" {
  config_path    = pathexpand(local.settings.kubeconfig_path)
  config_context = local.settings.kube_context
}

provider "kubernetes" {
  config_path    = pathexpand(local.settings.kubeconfig_path)
  config_context = local.settings.kube_context
}
