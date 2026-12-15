# Nebius Tunnel for Kubernetes

Publish public HTTPS endpoints for internal HTTP services through one [Nebius Tunnel (preview)](https://docs.nebius.com/tunnels). The module installs an agent in an existing namespace, creates its service account, and grants it the `applicationtunnel.agent` role on this tunnel. Configure the Nebius, Kubernetes, and Helm providers in the calling recipe.

```hcl
module "dashboard_tunnel" {
  source = "../modules/nebius-tunnel"

  parent_id = var.parent_id
  region    = var.region
  name      = "team-dashboard-tunnel"
  title     = "Team dashboard"
  namespace = "monitoring"
  services = {
    dashboard = {
      name   = "dashboard"
      target = "dashboard.monitoring.svc.cluster.local:80"
    }
  }
}

output "dashboard_url" {
  value = module.dashboard_tunnel.urls["dashboard"]
}
```

The map keys select entries in `urls`. Each service name forms part of its public hostname. The target application handles user authentication. The agent mounts its private key from a Kubernetes Secret. Terraform state also contains this key.

When deploying multiple tunnels in one project, choose a distinct IAM name prefix (`name`) for each. Set a distinct `release_name` for agents that share a namespace. If the caller creates the namespace, pass its resource attribute or declare a dependency so the namespace exists before Terraform creates the Secret.
