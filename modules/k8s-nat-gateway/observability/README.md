# NAT gateway observability

An opt-in, read-only exporter runs on each NAT node. It uses a prebuilt Python
image with no additional packages. No Prometheus or Grafana installation is
created, and no cloud credentials or Kubernetes API token are mounted.

## Enable

In k8s-training/terraform.tfvars, add this attribute to your existing object:

```hcl
nat_gateway = {
  enable_observability = true
}
```

Direct module callers can set `enable_observability = true`. Review and apply
the Terraform plan. Exporter changes do not change node cloud-init or require a
node rollout. Installing the continuous health timer on existing nodes does require a rollout.

Add `scrape-config.yaml` to your existing Prometheus `scrape_configs`. The
Prometheus service account needs list/watch Pod access in namespace nat-gateway.
If annotation-based discovery already scrapes these Pods, exclude them from that
job to avoid duplicate ingestion. The supplied dashboard expects the job label
`nebius-nat-gateway` and the `node` label from the supplied scrape configuration.

Import `dashboard.json` into Grafana and select your Prometheus datasource.
Load `alerts.yaml` through your existing Prometheus rule-file provisioning, or
put its `groups` under `spec.groups` in a PrometheusRule selected by your operator.
Rule and dashboard installation is explicit; no operator CRDs are required by
this Terraform module.

## Access and metrics

The exporter listens on the node's internal IP, TCP 19101. The existing Cilium
host policy restricts gateway ingress to cluster entities. Verify host firewall
enforcement before enabling it. An external Prometheus needs an explicitly
reviewed private network and host-policy path; do not expose this endpoint to the
Internet. There is no endpoint authentication. Host-network and read-only hostPath
access must be allowed by your admission policy; the container otherwise runs as
a non-root user with all capabilities dropped and a read-only root filesystem.

- Traffic, errors, and drops are counters from the gateway's selected interface.
  They include host/control traffic and both sides of forwarded flows. They are
  not NAT-only throughput; do not sum receive and transmit as useful bandwidth.
- Conntrack entries and capacity apply to the host network namespace, including
  non-NAT connections. Interface drops do not measure conntrack insert failures.
- Local health and its timestamp come from the continuous health timer.
  Until updated cloud-init is rolled out, health is unavailable and the health alert fires. Network
  and conntrack metrics still work with the original gateway setup.
- Health older than 120 seconds, future timestamps, missing files, and a running
  or failed check never report healthy. A scrape succeeding does not prove NAT
  forwarding or Internet connectivity.
- Missing kernel data emits a collector-failure metric rather than a misleading
  zero. Scrape failures and an empty discovery job have separate alerts.
- Per-node disappearance while other exporters remain requires your existing
  DaemonSet desired-versus-ready alerting (for example kube-state-metrics).

## Validate before rollout

```sh
python3 -m unittest discover -s modules/k8s-nat-gateway/tests -v
kubectl -n nat-gateway rollout status daemonset/nat-gateway-metrics
kubectl -n nat-gateway get pods -l app=nat-gateway-metrics -o wide
```

In Prometheus, check `up{job="nebius-nat-gateway"}` for every expected gateway,
then verify all collector-success values are 1. Generate traffic from a private
worker and inspect per-node traffic and conntrack panels. In a disposable cluster,
stop the health timer and confirm health becomes stale after two minutes. Test
scrape failure and restart recovery separately. The local unit tests use file
fixtures; they do not prove Kubernetes hostPath behavior, host firewall access,
Grafana rendering, or live Prometheus integration.

Disable the flag and apply to remove the exporter. Remove the scrape job/rules
separately to avoid stale alerts. NAT forwarding resources are unchanged.
