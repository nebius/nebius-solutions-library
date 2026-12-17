mock_provider "helm" {}
mock_provider "kubernetes" {}
mock_provider "kubectl" {}
mock_provider "random" {}
mock_provider "http" {}
mock_provider "time" {}
mock_provider "tls" {}
mock_provider "units" {}

override_module {
  target = module.o11y
}

override_resource {
  override_during = plan
  target          = module.grafana_tunnel[0].nebius_tunnel_v1_tunnel.this
  values = {
    id = "applicationtunnel-e00abcdef123456789"
  }
}

variables {
  tenant_id = "tenant-test-only"
  parent_id = "project-test-only"
  subnet_id = "vpcsubnet-test-only"
  region    = "eu-west1"
  iam_token = "test-token"
  ssh_public_key = {
    key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITest grafana-tunnel"
  }
  gpu_nodes_platform = "gpu-h200-sxm"
  gpu_nodes_preset   = "8gpu-128vcpu-1600gb"
  loki = {
    enabled = false
  }
}

run "nebius_grafana_only" {
  command = plan

  variables {
    grafana_tunnel    = { enabled = true }
    enable_grafana    = true
    enable_prometheus = false
  }

  plan_options {
    target = [module.grafana_tunnel]
  }

  assert {
    condition     = local.grafana_tunnel_enabled && length(module.grafana_tunnel) == 1
    error_message = "Grafana by Nebius must create one tunnel when tunneling is enabled."
  }

  assert {
    condition     = length(output.grafana_tunnel_urls) == 1 && output.grafana_tunnel_urls["nebius"] == "https://nebiusgrafana-abcdef123456789.tunnel.applications.eu-west1.nebius.cloud"
    error_message = "The Grafana by Nebius URL must follow the public Nebius Tunnel URL format."
  }
}

run "prometheus_grafana_only" {
  command = plan

  variables {
    grafana_tunnel    = { enabled = true }
    enable_grafana    = false
    enable_prometheus = true
  }

  plan_options {
    target = [module.grafana_tunnel]
  }

  assert {
    condition     = length(output.grafana_tunnel_urls) == 1 && output.grafana_tunnel_urls["prometheus"] == "https://prometheusgrafana-abcdef123456789.tunnel.applications.eu-west1.nebius.cloud"
    error_message = "The Prometheus Grafana URL must follow the public Nebius Tunnel URL format."
  }
}

run "both_grafana_implementations" {
  command = plan

  variables {
    grafana_tunnel    = { enabled = true }
    enable_grafana    = true
    enable_prometheus = true
  }

  plan_options {
    target = [module.grafana_tunnel]
  }

  assert {
    condition     = length(module.grafana_tunnel) == 1 && length(output.grafana_tunnel_urls) == 2
    error_message = "Both Grafana implementations must share one tunnel and receive two URLs."
  }

  assert {
    condition     = toset(keys(output.grafana_tunnel_urls)) == toset(["nebius", "prometheus"])
    error_message = "Both Grafana implementations must receive public URLs."
  }
}

run "tunnel_disabled_by_default" {
  command = plan

  variables {
    enable_grafana    = true
    enable_prometheus = true
  }

  plan_options {
    target = [module.grafana_tunnel]
  }

  assert {
    condition     = !local.grafana_tunnel_enabled && length(module.grafana_tunnel) == 0 && length(output.grafana_tunnel_urls) == 0
    error_message = "Omitting grafana_tunnel must create no tunnel and publish no URLs."
  }
}

run "tunnel_explicitly_disabled" {
  command = plan

  variables {
    enable_grafana    = true
    enable_prometheus = true
    grafana_tunnel = {
      enabled = false
    }
  }

  plan_options {
    target = [module.grafana_tunnel]
  }

  assert {
    condition     = !local.grafana_tunnel_enabled && length(module.grafana_tunnel) == 0 && length(output.grafana_tunnel_urls) == 0
    error_message = "Disabling the tunnel must create no tunnel and publish no URLs."
  }
}

run "no_grafana_enabled" {
  command = plan

  variables {
    grafana_tunnel    = { enabled = true }
    enable_grafana    = false
    enable_prometheus = false
  }

  plan_options {
    target = [module.grafana_tunnel]
  }

  assert {
    condition     = !local.grafana_tunnel_enabled && length(module.grafana_tunnel) == 0 && length(output.grafana_tunnel_urls) == 0
    error_message = "No tunnel must be created when neither Grafana implementation is enabled."
  }
}

run "select_private_api_endpoint" {
  command = plan

  variables {
    enable_k8s_node_group_sa     = false
    mk8s_cluster_public_endpoint = false
  }

  override_resource {
    target          = nebius_mk8s_v1_cluster.k8s-cluster
    override_during = plan
    values = {
      status = {
        control_plane = {
          endpoints = {
            private_endpoint = "https://private.example.test"
            public_endpoint  = null
          }
        }
      }
    }
  }

  assert {
    condition     = local.kubernetes_api_endpoint == "https://private.example.test"
    error_message = "The shared providers must select the private API endpoint."
  }
}

run "select_public_api_endpoint" {
  command = plan

  variables {
    enable_k8s_node_group_sa     = false
    mk8s_cluster_public_endpoint = true
  }

  override_resource {
    target          = nebius_mk8s_v1_cluster.k8s-cluster
    override_during = plan
    values = {
      status = {
        control_plane = {
          endpoints = {
            private_endpoint = "https://private.example.test"
            public_endpoint  = "https://public.example.test"
          }
        }
      }
    }
  }

  assert {
    condition     = local.kubernetes_api_endpoint == "https://public.example.test"
    error_message = "The shared providers must select the public API endpoint."
  }
}
