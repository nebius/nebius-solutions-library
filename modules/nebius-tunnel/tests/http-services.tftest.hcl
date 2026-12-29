mock_provider "nebius" {
  mock_resource "nebius_iam_v1_service_account" {
    defaults = { id = "serviceaccount-e00abcdef123456789" }
  }
  mock_resource "nebius_iam_v1_group" {
    defaults = { id = "group-e00abcdef123456789" }
  }
}
mock_provider "kubernetes" {}
mock_provider "helm" {}

variables {
  parent_id    = "project-e00abcdef123456789"
  region       = "eu-west1"
  name         = "test-tools"
  title        = "Internal tools"
  namespace    = "tools"
  release_name = "tools-agent"
  services = {
    status = { name = "statuspage", target = "status.tools.svc.cluster.local:8080" }
    docs   = { name = "teamdocs", target = "docs.tools.svc.cluster.local:80" }
  }
}

override_resource {
  target = nebius_tunnel_v1_tunnel.this
  values = { id = "applicationtunnel-e00abcdef123456789" }
}

run "publish_http_services" {
  command = apply

  assert {
    condition     = helm_release.agent.wait && helm_release.agent.atomic
    error_message = "An opted-in tunnel must wait for the agent and roll back a failed Helm install."
  }

  assert {
    condition = output.urls == tomap({
      status = "https://statuspage-abcdef123456789.tunnel.applications.eu-west1.nebius.cloud"
      docs   = "https://teamdocs-abcdef123456789.tunnel.applications.eu-west1.nebius.cloud"
    })
    error_message = "Each output alias must resolve to its configured service hostname."
  }

  assert {
    condition = yamldecode(helm_release.agent.values[0]).config.services == [
      { name = "teamdocs", target = "docs.tools.svc.cluster.local:80", type = "http" },
      { name = "statuspage", target = "status.tools.svc.cluster.local:8080", type = "http" },
    ]
    error_message = "The agent must forward both public endpoints to their configured HTTP targets."
  }

  assert {
    condition = (
      helm_release.agent.namespace == var.namespace &&
      kubernetes_secret_v1.agent.metadata[0].namespace == var.namespace &&
      yamldecode(helm_release.agent.values[0]).volumes[0].secret.secretName == "${var.release_name}-iam-key" &&
      nebius_iam_v1_access_permit.agent.resource_id == nebius_tunnel_v1_tunnel.this.id
    )
    error_message = "The agent must use the deployment namespace, release-specific Secret, and tunnel-scoped permission."
  }
}

run "reject_duplicate_endpoint_names" {
  command = plan

  variables {
    services = {
      first  = { name = "tools", target = "first:80" }
      second = { name = "tools", target = "second:80" }
    }
  }

  expect_failures = [var.services]
}

run "reject_empty_service_name" {
  command = plan

  variables {
    services = { docs = { name = "", target = "docs:80" } }
  }

  expect_failures = [var.services]
}

run "reject_uppercase_service_name" {
  command = plan

  variables {
    services = { docs = { name = "Docs", target = "docs:80" } }
  }

  expect_failures = [var.services]
}

run "reject_hyphen_service_name" {
  command = plan

  variables {
    services = { docs = { name = "team-docs", target = "docs:80" } }
  }

  expect_failures = [var.services]
}

run "reject_too_long_service_name" {
  command = plan

  variables {
    services = { docs = { name = "aaaaaaaaaaaaaaaaaaaaa", target = "docs:80" } }
  }

  expect_failures = [var.services]
}

run "accept_service_name_boundaries" {
  command = plan

  variables {
    services = {
      short = { name = "1", target = "first:80" }
      long  = { name = "abcdefghijklmnopqr12", target = "second:80" }
    }
  }
}
