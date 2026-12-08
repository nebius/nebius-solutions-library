# Inputs and dependencies of the platform's workload-secrets.tf.
terraform {
  required_providers {
    nebius     = { source = "nebius/nebius", version = ">= 0.6.23" }
    kubectl    = { source = "gavinbunney/kubectl" }
    kubernetes = { source = "hashicorp/kubernetes" }
    helm       = { source = "hashicorp/helm" }
  }
}

variable "target" {
  type    = string
  default = "hub"
}

variable "upgrade_eso" {
  type    = bool
  default = false
}

variable "configure_secret" {
  type    = bool
  default = true
}

variable "federate_hub" {
  type    = bool
  default = false
}

locals {
  f = {
    name = "test-fleet"
    secrets = {
      external_secrets_chart_version = var.upgrade_eso ? "2.15.0" : "2.2.0"
      mysterybox_credentials_secret  = "test-bootstrap"
      workload_secrets = var.configure_secret ? {
        app = {
          namespace                  = "models"
          create_namespace           = false
          name                       = "app-credentials"
          secret_id                  = "mbsec-example"
          version                    = null
          federated_service_accounts = var.federate_hub ? { hub = "serviceaccount-test" } : {}
        }
      } : {}
    }
  }
  cluster = {
    project_id = "project-${var.target}"
    cluster_id = "mk8scluster-${var.target}"
  }
}

resource "kubernetes_namespace_v1" "ns" {
  for_each = toset(["models"])

  metadata {
    name = each.key
  }
}

resource "helm_release" "tenant" {
  for_each = {}
  name     = each.key
  chart    = "unused"
}
