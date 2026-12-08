variables {
  fleet = {
    name = "secretstash-test"
    control_plane = {
      region     = "eu-north1"
      project_id = "project-test"
      subnet_id  = "vpcsubnet-test"
    }
    regions = {
      eu-north1 = {
        id         = "hub"
        project_id = "project-test"
        subnet_id  = "vpcsubnet-test"
        pools      = {}
      }
    }
    edge = { acme = { email = "ops@fleet.example" } }
    secrets = {
      mysterybox_credentials_secret = "secretstash-bootstrap"
      workload_secrets = {
        app = {
          namespace = "models"
          name      = "app-credentials"
          secret_id = "mbsec-test"
        }
      }
    }
  }
}

run "existing_credentials_config" {
  command = plan

  assert {
    condition = (
      output.fleet.secrets.external_secrets_chart_version == "2.2.0" &&
      output.fleet.secrets.mysterybox_credentials_secret == "secretstash-bootstrap" &&
      length(output.fleet.secrets.workload_secrets.app.federated_service_accounts) == 0
    )
    error_message = "An existing credentials-only config must keep ESO 2.2.0 and opt out of federation."
  }
}

run "mixed_cluster_auth" {
  command = plan

  variables {
    fleet = merge(run.existing_credentials_config.fleet, {
      secrets = merge(run.existing_credentials_config.fleet.secrets, {
        external_secrets_chart_version = "2.15.0"
        workload_secrets = {
          app = merge(run.existing_credentials_config.fleet.secrets.workload_secrets.app, {
            federated_service_accounts = { hub = "serviceaccount-test" }
          })
        }
      })
    })
  }

  assert {
    condition = (
      toset(output.cluster_ids) == toset(["control", "hub"]) &&
      toset(keys(output.fleet.secrets.workload_secrets.app.federated_service_accounts)) == toset(["hub"]) &&
      output.fleet.secrets.mysterybox_credentials_secret == "secretstash-bootstrap"
    )
    error_message = "The region alias should select federation while the dedicated control cluster can still use credentials."
  }
}

run "uncovered_cluster_without_credentials" {
  command = plan

  variables {
    fleet = merge(run.mixed_cluster_auth.fleet, {
      secrets = merge(run.mixed_cluster_auth.fleet.secrets, { mysterybox_credentials_secret = null })
    })
  }

  expect_failures = [var.fleet]
}

run "all_clusters_federated" {
  command = plan

  variables {
    fleet = merge(run.mixed_cluster_auth.fleet, {
      secrets = merge(run.mixed_cluster_auth.fleet.secrets, {
        mysterybox_credentials_secret = null
        workload_secrets = {
          app = merge(run.mixed_cluster_auth.fleet.secrets.workload_secrets.app, {
            federated_service_accounts = { hub = "serviceaccount-test", control = "serviceaccount-control" }
          })
        }
      })
    })
  }
}
