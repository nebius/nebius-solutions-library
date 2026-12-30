# Unit tests for var.namespace_role_bindings. The kubernetes provider is
# mocked, so these tests need no cluster and create nothing.
mock_provider "kubernetes" {}

variables {
  namespace_role_bindings = {
    ml_edit = {
      namespace = "training"
      role_name = "edit"
      subjects  = [{ kind = "Group", name = "ml-team" }]
    }
  }
}

# Mocked apply, so the output can be checked too.
run "fills_in_defaults" {
  command = apply

  assert {
    condition     = kubernetes_role_binding_v1.this["ml_edit"].metadata[0].name == "ml_edit"
    error_message = "Binding name should fall back to the map key."
  }

  assert {
    condition     = kubernetes_role_binding_v1.this["ml_edit"].role_ref[0].kind == "ClusterRole"
    error_message = "role_kind should default to ClusterRole."
  }

  assert {
    condition = output.namespace_role_bindings["ml_edit"] == {
      id        = kubernetes_role_binding_v1.this["ml_edit"].id
      name      = "ml_edit"
      namespace = "training"
      role_kind = "ClusterRole"
      role_name = "edit"
    }
    error_message = "The namespace_role_bindings output should report name, namespace and role for each binding."
  }
}

run "binding_can_use_a_role" {
  command = plan

  variables {
    namespace_role_bindings = {
      ml_role = {
        name      = "ml-role"
        namespace = "training"
        role_kind = "Role"
        role_name = "pod-reader"
        subjects  = [{ kind = "Group", name = "ml-team" }]
      }
    }
  }

  assert {
    condition = (
      kubernetes_role_binding_v1.this["ml_role"].metadata[0].name == "ml-role" &&
      kubernetes_role_binding_v1.this["ml_role"].role_ref[0].kind == "Role" &&
      kubernetes_role_binding_v1.this["ml_role"].role_ref[0].name == "pod-reader"
    )
    error_message = "A binding with role_kind = \"Role\" should reference that Role."
  }
}

run "subjects_are_trimmed_and_get_api_group" {
  command = plan

  variables {
    namespace_role_bindings = {
      ml_edit = {
        namespace = " training "
        role_name = " edit "
        subjects = [
          { kind = "User", name = " alice " },
          { kind = "Group", name = "ml-team" },
        ]
      }
    }
  }

  assert {
    condition = (
      kubernetes_role_binding_v1.this["ml_edit"].metadata[0].namespace == "training" &&
      kubernetes_role_binding_v1.this["ml_edit"].role_ref[0].name == "edit"
    )
    error_message = "Namespace and role name should be trimmed."
  }

  assert {
    condition = [
      for subject in kubernetes_role_binding_v1.this["ml_edit"].subject : [subject.kind, subject.name]
    ] == [["User", "alice"], ["Group", "ml-team"]]
    error_message = "Every subject should keep its own kind and trimmed name, in order."
  }

  assert {
    condition = alltrue([
      for subject in kubernetes_role_binding_v1.this["ml_edit"].subject :
      subject.api_group == "rbac.authorization.k8s.io"
    ])
    error_message = "User and Group subjects without api_group should get rbac.authorization.k8s.io."
  }
}

run "binding_label_overrides_default" {
  command = plan

  variables {
    default_labels = { team = "ml-team", owner = "platform" }
    namespace_role_bindings = {
      ml_edit = {
        namespace = "training"
        role_name = "edit"
        subjects  = [{ kind = "Group", name = "ml-team" }]
        labels    = { team = "inference-team" }
      }
    }
  }

  assert {
    condition     = kubernetes_role_binding_v1.this["ml_edit"].metadata[0].labels["team"] == "inference-team"
    error_message = "The binding's own label should override the default."
  }

  assert {
    condition     = kubernetes_role_binding_v1.this["ml_edit"].metadata[0].labels["owner"] == "platform"
    error_message = "Default labels the binding doesn't set should remain."
  }
}

# Validation. variables.tf has its own copy of these rules for
# namespace_role_bindings, so they are tested separately from cluster bindings.

run "rejects_unknown_role_kind" {
  command = plan

  variables {
    namespace_role_bindings = {
      ml_edit = {
        namespace = "training"
        role_kind = "Admin"
        role_name = "edit"
        subjects  = [{ kind = "Group", name = "ml-team" }]
      }
    }
  }

  expect_failures = [var.namespace_role_bindings]
}

run "rejects_unknown_subject_kind" {
  command = plan

  variables {
    namespace_role_bindings = {
      ml_edit = {
        namespace = "training"
        role_name = "edit"
        subjects  = [{ kind = "Robot", name = "ml-team" }]
      }
    }
  }

  expect_failures = [var.namespace_role_bindings]
}

run "rejects_service_account_without_namespace" {
  command = plan

  variables {
    namespace_role_bindings = {
      ml_edit = {
        namespace = "training"
        role_name = "edit"
        subjects  = [{ kind = "ServiceAccount", name = "ml-team" }]
      }
    }
  }

  expect_failures = [var.namespace_role_bindings]
}

# Current behavior, not necessarily intended. These document what the module
# does today. If the module changes on purpose, update the test with it.

# Validation compares `kind` before main.tf trims it, so a padded kind is
# rejected. Same rule as rejects_unknown_subject_kind; kept to document the quirk.
run "current_behavior_padded_subject_kind_is_rejected" {
  command = plan

  variables {
    namespace_role_bindings = {
      ml_edit = {
        namespace = "training"
        role_name = "edit"
        subjects  = [{ kind = " Group ", name = "ml-team" }]
      }
    }
  }

  expect_failures = [var.namespace_role_bindings]
}

# Validation does not check api_group on ServiceAccount subjects, so an
# explicit value is kept. A real cluster may reject it at apply; not verified.
run "current_behavior_service_account_keeps_explicit_api_group" {
  command = plan

  variables {
    namespace_role_bindings = {
      ml_edit = {
        namespace = "training"
        role_name = "edit"
        subjects = [{
          kind      = "ServiceAccount"
          name      = "runner"
          namespace = "training"
          api_group = "rbac.authorization.k8s.io"
        }]
      }
    }
  }

  assert {
    condition     = kubernetes_role_binding_v1.this["ml_edit"].subject[0].api_group == "rbac.authorization.k8s.io"
    error_message = "An explicit api_group on a ServiceAccount subject is currently passed through."
  }
}
