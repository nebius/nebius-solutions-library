terraform {
  required_version = ">= 1.11.4"

  required_providers {
    nebius = {
      source  = "nebius/nebius"
      version = ">= 0.6.70"
    }
    kubernetes = {
      source = "hashicorp/kubernetes"
    }
    units = {
      source  = "dstaroff/units"
      version = ">=1.1.1"
    }

    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.0"
    }
    kubectl = {
      source  = "gavinbunney/kubectl"
      version = ">=1.19.0"
    }
  }
}

locals {
  cluster_endpoints       = nebius_mk8s_v1_cluster.k8s-cluster.status.control_plane.endpoints
  kubernetes_api_endpoint = var.mk8s_cluster_public_endpoint ? local.cluster_endpoints.public_endpoint : local.cluster_endpoints.private_endpoint
}

provider "helm" {
  kubernetes = {
    host                   = local.kubernetes_api_endpoint
    cluster_ca_certificate = nebius_mk8s_v1_cluster.k8s-cluster.status.control_plane.auth.cluster_ca_certificate
    token                  = var.iam_token
  }
}

provider "kubernetes" {
  host                   = local.kubernetes_api_endpoint
  cluster_ca_certificate = nebius_mk8s_v1_cluster.k8s-cluster.status.control_plane.auth.cluster_ca_certificate
  token                  = var.iam_token
}

provider "kubectl" {
  apply_retry_count      = 5
  host                   = local.kubernetes_api_endpoint
  cluster_ca_certificate = nebius_mk8s_v1_cluster.k8s-cluster.status.control_plane.auth.cluster_ca_certificate
  token                  = var.iam_token
  load_config_file       = false
}
