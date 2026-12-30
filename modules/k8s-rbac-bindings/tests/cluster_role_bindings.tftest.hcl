# Unit tests for var.cluster_role_bindings. The kubernetes provider is mocked,
# so these tests need no cluster and create nothing.
mock_provider "kubernetes" {}

variables {
  cluster_role_bindings = {
    viewers = {
      role_name = "view"
      subjects  = [{ kind = "Group", name = "viewers" }]
    }
  }
}

# Mocked apply, so the output can be checked too.
run "binding_renders_role_subjects_and_output" {
  command = apply

  variables {
    cluster_role_bindings = {
      viewers = {
        role_name = "view"
        subjects = [
          { kind = "Group", name = "viewers" },
          { kind = "ServiceAccount", name = "monitor", namespace = "monitoring" },
        ]
      }
    }
  }

  assert {
    condition = (
      kubernetes_cluster_role_binding_v1.this["viewers"].metadata[0].name == "viewers" &&
      kubernetes_cluster_role_binding_v1.this["viewers"].role_ref[0].kind == "ClusterRole" &&
      kubernetes_cluster_role_binding_v1.this["viewers"].role_ref[0].name == "view"
    )
    error_message = "A cluster role binding should be named after its key and reference the ClusterRole."
  }

  assert {
    condition = [
      for subject in kubernetes_cluster_role_binding_v1.this["viewers"].subject : [subject.kind, subject.name]
    ] == [["Group", "viewers"], ["ServiceAccount", "monitor"]]
    error_message = "Every subject should keep its own kind and name, in order."
  }

  assert {
    condition = (
      kubernetes_cluster_role_binding_v1.this["viewers"].subject[0].api_group == "rbac.authorization.k8s.io" &&
      kubernetes_cluster_role_binding_v1.this["viewers"].subject[1].namespace == "monitoring"
    )
    error_message = "A Group should get the RBAC api_group, and a ServiceAccount should keep its namespace."
  }

  assert {
    condition     = output.cluster_role_bindings["viewers"].name == "viewers" && output.cluster_role_bindings["viewers"].role_name == "view"
    error_message = "The cluster_role_bindings output should report each binding and its role."
  }
}

run "binding_label_overrides_default" {
  command = plan

  variables {
    default_labels = { owner = "platform", team = "infra" }
    cluster_role_bindings = {
      viewers = {
        role_name = "view"
        subjects  = [{ kind = "Group", name = "viewers" }]
        labels    = { owner = "observability" }
      }
    }
  }

  assert {
    condition     = kubernetes_cluster_role_binding_v1.this["viewers"].metadata[0].labels == tomap({ owner = "observability", team = "infra" })
    error_message = "A cluster role binding should get the default labels, with its own labels winning."
  }
}

# Validation. variables.tf has its own copy of these rules for
# cluster_role_bindings, so they are tested separately from namespace bindings.

run "rejects_unknown_subject_kind" {
  command = plan

  variables {
    cluster_role_bindings = {
      viewers = {
        role_name = "view"
        subjects  = [{ kind = "Robot", name = "viewers" }]
      }
    }
  }

  expect_failures = [var.cluster_role_bindings]
}

run "rejects_service_account_without_namespace" {
  command = plan

  variables {
    cluster_role_bindings = {
      viewers = {
        role_name = "view"
        subjects  = [{ kind = "ServiceAccount", name = "monitor" }]
      }
    }
  }

  expect_failures = [var.cluster_role_bindings]
}
