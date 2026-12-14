# Live validation

Tested December 11, 2026 in an isolated me-west1 Kubernetes 1.36.6 cluster:
one private worker, two dedicated cpu-d3 / 4vcpu-16gb NAT gateways, separate
VPC/subnets, Cilium host firewall enabled. No existing workload cluster was modified.
Prometheus 3.5.0 scraped every five seconds; Grafana 12.3.0 used the supplied
dashboard and a provisioned Prometheus datasource.

## Configuration repair

Each fault was injected into one gateway at a time. A separate 90-second systemd
rollback timer was armed first. Recovery completed before that fallback; the
health service journal confirmed detection and repair. The fallback was canceled
after successful recovery. The clocks below include kubectl round trips and are
observed recovery times, not an SLA or a bound on client disruption.

| Fault | Gateway A | Gateway B |
| --- | --- | --- |
| net.ipv4.ip_forward changed to 0 | 12.32 s | 17.98 s |
| Module's POSTROUTING jump removed | 9.79 s | 8.10 s |

The private worker's HTTPS source IP changed from default egress to an address
in the reserved NAT pool after attaching the worker route table. After repair,
12 consecutive HTTPS requests and 12 UDP DNS requests succeeded. This is not a
continuous traffic-loss measurement during faults or a load-balancer failover test.

## Grafana data validation

The provisioned dashboard was retrieved from Grafana, and every panel's actual
queries were submitted through Grafana's datasource query API. All seven panels
returned samples for the live gateways: exporter status, local health,
conntrack usage, interface traffic, drops/errors, health age, and collector status.
Traffic was nonzero; drops/errors were zero in this run. No synthetic metrics
were inserted. Browser layout/screenshots have not been validated.

Live execution caught a PromQL collision in the original drops/errors query:
rate() removes metric names, leaving four counters with identical labels. The
panel now uses four separate queries and explicit legends. A regression test
covers that structure, and all panel queries were rerun successfully.

The exporter was accessible from in-cluster Prometheus. A connection attempt to
TCP 19101 through a gateway public IP timed out. This is a reachability check
from one external vantage point, not a comprehensive firewall audit.

## Stale health and alert recovery

Stopped one gateway's timer without changing forwarding. The health metric
became zero when its result exceeded the 120-second freshness limit; the
NatLocalHealthUnhealthyOrUnknown alert then reached Firing after its two-minute
hold period (observed about 238 seconds after stopping the timer, accounting for
the age of the last result). Restarting the timer and running a check restored
health to 1 and cleared the alert. A 420-second timer restart fallback was armed
before the test and canceled after cleanup.

## Remaining coverage

Reboots, kubelet restarts, rolling upgrades, persistent failed repairs, saturated
conntrack, sustained throughput, and automatic unhealthy-backend withdrawal are
outside this run. Unhealthy-backend withdrawal is not implemented by this module.

## CI follow-up: December 14

PR #1370's live k8s-training job exceeded its 110-minute deadline while waiting
for an H200 node. The surviving node group reported `NotEnoughResources` and
`NodeProvisioningTimeout`; this was GPU provisioning failure, not a NAT assertion.
The watchdog recognized older event names only. It now also recognizes
`ComputeInstanceOperationFailed` errors and stopped-node provisioning timeouts,
while ignoring historical failures on a fully ready group.

The explicit `ci:skip-gpu-tests` PR label replaces the GPU-dependent k8s-training
and KubeRay apply/NCCL suites with 26 plan-only checks. It does not certify live
GPU provisioning or NCCL. Removing the label restores the full live suite; other
solutions retain their live tests. The workflow logs the skip and lists it in the
job summary. NAT health/metrics tests run without cloud credentials regardless
of the label.

Local checks passed: 26 Terraform plan tests, 14 NAT regression tests, and 33
environment/watchdog/CI-selection tests. The fixed event filter also identified
the stopped-node timeout on the actual failed CI node group using a read-only
query. These checks supplement, rather than replace, the CPU NAT live validation
above.
