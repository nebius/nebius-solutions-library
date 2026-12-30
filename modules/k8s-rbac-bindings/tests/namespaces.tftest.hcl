# Unit tests for var.namespaces. The kubernetes provider is mocked, so these
# tests need no cluster and create nothing.
mock_provider "kubernetes" {}

variables {
  namespaces = { training = {} }
}

# Mocked apply, so the output can be checked too.
run "blank_name_falls_back_to_key" {
  command = apply

  variables {
    namespaces = { training = { name = "   " } }
  }

  assert {
    condition     = kubernetes_namespace_v1.this["training"].metadata[0].name == "training"
    error_message = "A blank or missing namespace name should fall back to the map key."
  }

  assert {
    condition     = output.namespaces["training"].name == "training"
    error_message = "The namespaces output should report each created namespace."
  }
}

run "metadata_merges_labels_and_keeps_annotations" {
  command = plan

  variables {
    default_labels = { owner = "platform", tier = "cpu" }
    namespaces = {
      training = {
        labels      = { tier = "gpu" }
        annotations = { contact = "ml-team" }
      }
    }
  }

  assert {
    condition     = kubernetes_namespace_v1.this["training"].metadata[0].labels == tomap({ owner = "platform", tier = "gpu" })
    error_message = "A namespace should get the default labels, with its own labels winning."
  }

  assert {
    condition     = kubernetes_namespace_v1.this["training"].metadata[0].annotations == tomap({ contact = "ml-team" })
    error_message = "Namespace annotations should be passed through unchanged."
  }
}
