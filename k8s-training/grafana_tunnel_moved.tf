moved {
  from = nebius_tunnel_v1_tunnel.grafana[0]
  to   = module.grafana_tunnel[0].nebius_tunnel_v1_tunnel.this
}

moved {
  from = nebius_iam_v1_service_account.grafana_tunnel_agent[0]
  to   = module.grafana_tunnel[0].nebius_iam_v1_service_account.agent
}

moved {
  from = nebius_iam_v1_group.grafana_tunnel_agents[0]
  to   = module.grafana_tunnel[0].nebius_iam_v1_group.agents
}

moved {
  from = nebius_iam_v1_group_membership.grafana_tunnel_agent[0]
  to   = module.grafana_tunnel[0].nebius_iam_v1_group_membership.agent
}

moved {
  from = nebius_iam_v1_access_permit.grafana_tunnel_agent[0]
  to   = module.grafana_tunnel[0].nebius_iam_v1_access_permit.agent
}

moved {
  from = tls_private_key.grafana_tunnel_agent[0]
  to   = module.grafana_tunnel[0].tls_private_key.agent
}

moved {
  from = nebius_iam_v1_auth_public_key.grafana_tunnel_agent[0]
  to   = module.grafana_tunnel[0].nebius_iam_v1_auth_public_key.agent
}

moved {
  from = kubernetes_secret_v1.grafana_tunnel_agent[0]
  to   = module.grafana_tunnel[0].kubernetes_secret_v1.agent
}

moved {
  from = helm_release.grafana_tunnel_agent[0]
  to   = module.grafana_tunnel[0].helm_release.agent
}
