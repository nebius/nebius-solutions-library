mock_provider "nebius" {}
mock_provider "kubectl" {}
mock_provider "kubernetes" {}
mock_provider "helm" {}

run "empty_legacy_fleet" {
  command   = plan
  state_key = "empty"
  variables {
    configure_secret = false
  }
}

run "stage_federated_crds" {
  command   = plan
  state_key = "empty"
  variables {
    configure_secret = false
    upgrade_eso      = true
  }
}

run "legacy_default" {
  command   = plan
  state_key = "default"
}

run "credentials_state" {
  command   = apply
  state_key = "migration"
  variables {
    upgrade_eso = true
  }
}

run "migrate_hub" {
  command   = plan
  state_key = "migration"
  variables {
    upgrade_eso  = true
    federate_hub = true
  }
}

run "federated_state" {
  command   = apply
  state_key = "migration"
  variables {
    upgrade_eso  = true
    federate_hub = true
  }
}

run "rollback_hub" {
  command   = plan
  state_key = "migration"
  variables {
    upgrade_eso = true
  }
}

run "control_fallback" {
  command   = plan
  state_key = "control"
  variables {
    target       = "control"
    upgrade_eso  = true
    federate_hub = true
  }
}
