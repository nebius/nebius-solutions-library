variable "namespace" {
  description = "Namespace where the ExternalSecret target Secret will be created."
  type        = string

  validation {
    condition     = try(trimspace(var.namespace) != "", false)
    error_message = "namespace must be a non-blank Kubernetes namespace name."
  }
}

variable "create_namespace" {
  description = "Whether to create the namespace used by the ExternalSecret and, when applicable, the SecretStore."
  type        = bool
  default     = false
}

variable "secret_store_kind" {
  description = "Kind of External Secrets store reference to use."
  type        = string
  default     = "SecretStore"

  validation {
    condition     = contains(["SecretStore", "ClusterSecretStore"], var.secret_store_kind)
    error_message = "secret_store_kind must be SecretStore or ClusterSecretStore."
  }
}

variable "secret_store_name" {
  description = "Name of the SecretStore or ClusterSecretStore used by the ExternalSecret."
  type        = string
}

variable "create_secret_store" {
  description = "Whether to create the referenced SecretStore or ClusterSecretStore."
  type        = bool
  default     = true
}

variable "api_domain" {
  description = "Nebius API domain used by the External Secrets MysteryBox provider."
  type        = string
  default     = "api.nebius.cloud:443"
}

variable "service_account_credentials_secret_name" {
  description = "Name of the Kubernetes Secret that stores Nebius service account credentials in Subject Credentials JSON format. Required when creating a store without workload_identity."
  type        = string
  default     = null
  nullable    = true
}

variable "service_account_credentials_secret_key" {
  description = "Key inside the Kubernetes Secret that stores the Nebius service account credentials JSON. Required when creating a store without workload_identity."
  type        = string
  default     = null
  nullable    = true
}

variable "workload_identity" {
  description = "Opt-in Nebius IAM workload identity for a store created by this module. The Kubernetes service account namespace defaults to namespace. Requires ESO 2.10.0 or later, a federated credential, and TokenRequest permissions for ESO."
  type = object({
    service_account_name      = string
    service_account_namespace = optional(string)
    iam_service_account_id    = string
    token_request = optional(object({
      controller_namespace            = string
      controller_service_account_name = string
    }))
  })
  default = null

  validation {
    condition     = var.workload_identity == null || var.create_secret_store == true
    error_message = "workload_identity requires create_secret_store = true. When using an existing store, configure workload identity on that store and leave workload_identity unset in this module."
  }

  validation {
    condition = var.workload_identity == null ? true : (
      try(trimspace(var.workload_identity.service_account_name) != "", false) &&
      can(regex("^serviceaccount-[a-z][a-z0-9]{2,}$", trimspace(var.workload_identity.iam_service_account_id))) &&
      (var.workload_identity.service_account_namespace == null ? true : trimspace(var.workload_identity.service_account_namespace) != "")
    )
    error_message = "workload_identity requires a non-empty Kubernetes service account name and a valid Nebius IAM service account ID. If supplied, the service account namespace must also be non-empty."
  }

  validation {
    condition = try(var.workload_identity.token_request, null) == null ? true : (
      try(trimspace(var.workload_identity.token_request.controller_namespace) != "", false) &&
      try(trimspace(var.workload_identity.token_request.controller_service_account_name) != "", false)
    )
    error_message = "workload_identity.token_request requires a controller namespace and service account name."
  }
}

variable "ca_provider_secret_name" {
  description = "Optional Secret name that holds a custom CA certificate for the MysteryBox API endpoint."
  type        = string
  default     = null
  nullable    = true
}

variable "ca_provider_secret_key" {
  description = "Key inside the custom CA Secret that contains the certificate. Required when ca_provider_secret_name is set."
  type        = string
  default     = "ca.crt"
}

variable "external_secret_name" {
  description = "Optional name for the ExternalSecret resource. Defaults to target_secret_name."
  type        = string
  default     = null
  nullable    = true
}

variable "target_secret_name" {
  description = "Name of the Kubernetes Secret that External Secrets should keep reconciled from MysteryBox."
  type        = string

  validation {
    condition     = try(trimspace(var.target_secret_name) != "", false)
    error_message = "target_secret_name must be a non-blank Kubernetes Secret name."
  }
}

variable "mysterybox_secret_id" {
  description = "Nebius MysteryBox secret ID to extract into the target Kubernetes Secret."
  type        = string
}

variable "mysterybox_secret_version" {
  description = "Optional MysteryBox secret version. If unset, External Secrets uses the primary version."
  type        = string
  default     = null
  nullable    = true
}

variable "refresh_interval" {
  description = "How often External Secrets should refresh the target Secret from MysteryBox."
  type        = string
  default     = "1h"
}

variable "creation_policy" {
  description = "External Secrets target creation policy."
  type        = string
  default     = "Owner"

  validation {
    condition     = contains(["Owner", "Orphan", "Merge", "None"], var.creation_policy)
    error_message = "creation_policy must be Owner, Orphan, Merge, or None."
  }
}

variable "deletion_policy" {
  description = "Optional External Secrets target deletion policy."
  type        = string
  default     = null
  nullable    = true

  validation {
    condition = (
      var.deletion_policy == null ||
      contains(["Delete", "Merge", "Retain"], var.deletion_policy)
    )
    error_message = "deletion_policy must be null, Delete, Merge, or Retain."
  }
}
