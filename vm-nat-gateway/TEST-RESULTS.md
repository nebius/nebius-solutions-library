# Sandbox validation: December 11, 2026

Tested in an isolated sandbox project in `us-central1`.
All times below are Pacific unless labeled UTC. This is a functional failover test, not a throughput
benchmark or production availability certification.

## Verified behavior

- The private client has no public IP. HTTPS traffic used the active gateway's
  public IP, confirmed with an external IP lookup.
- Disabling `net.ipv4.ip_forward` on A triggered automatic A-to-B failover.
  Injection: 17:42:11. Route-table switch completed: 17:42:41. First successful
  scheduled client probe: 17:42:48 (approximately 37 seconds after injection).
- Stopping active B triggered B-to-A failover. First failed probe: 17:43:19.
  Switch completed: 17:43:50. Successful scheduled probe: 17:43:57.
  The 60-second anti-flapping cooldown from the preceding test delayed this switch.
- The first stop test exposed release of automatically assigned public IPs.
  Both gateways were changed to separately reserved public allocations.
- With reserved IPs, stopping active A again triggered A-to-B failover. Last
  successful scheduled probe: 17:45:43. First failed probe: 17:45:58. Switch:
  17:46:30. First successful scheduled probe: 17:46:43. A manual client probe
  also succeeded at approximately 17:46:30. SSH fallback time contributes to
  observed detection latency when gateway A is stopped.
- After each switch, HTTPS source-IP checks matched the new active gateway,
  and UDP DNS queries from the client to `1.1.1.1` succeeded.
- Both gateways' host firewall rules restrict new SSH sessions to
  the operator's public `/32` and the controller's private `/32`.
- A restarted with the same reserved public IP; SSH, `vm-nat.service` and
  `net.ipv4.ip_forward=1` were verified after guest boot completed.
- Terraform validation and eight controller unit tests pass.
- Terraform destroy was verified with B active. All 56
  lab resources were removed, leaving empty state. Nebius confirmed removal of
  the controller IAM key, all three reserved public IPs, and all three route
  tables.
- Link-local metadata isolation was verified
  with A and B active in turn. The client received its own instance ID, and
  neither gateway saw metadata packets. DNS and HTTPS passed on both paths.

## Dedicated controller validation

The controller runs as a systemd service on its own VM, with a dedicated service
account and private management connections. No laptop controller was running.

- December 12 UTC: forwarding disabled on active B at 02:01:15; the controller
  switched to A at 02:01:36; its scheduled client probe passed at 02:01:41.
  Recovery was approximately 27 seconds after injection.
- A separate client check confirmed gateway A's source IP and successful
  UDP DNS resolution through `1.1.1.1`.
- Killing the controller process at 02:03:39 caused systemd to restart it at
  02:03:44. It resumed healthy client checks at 02:03:45 without operator login
  or a routing change.
- Stopping active A was requested at 02:04:38 UTC. The first failed probe was
  at 02:04:48, the route switched to B at 02:05:06, and a scheduled client probe
  passed at 02:05:11. Recovery was approximately 33 seconds from the stop request.
  A separate client check confirmed B's source IP and UDP DNS.
- Controller reboot: the new boot began at 02:05:45 UTC, systemd started the
  controller at 02:05:57, and a healthy B-path probe was logged at 02:06:10.
  No manual service start or interactive authentication was required.
- Gateway A was restarted and verified with `vm-nat.service` active and
  forwarding enabled. The final Terraform plan reported no changes.

Final state: four VMs running, B active, A healthy standby, and the dedicated
controller enabled and running. No foreground laptop controller is required.

The lab incurs charges while deployed. See the README for service operations
and cleanup.

## Resources

Four CPU VMs: two gateways, one private client, and one controller. Each uses
2 vCPUs, 8 GiB RAM, and a 50 GiB Network SSD boot disk. Three reserved public
IPs serve the gateways and controller. Resource IDs and addresses are omitted
from this public report; Terraform outputs identify them in a deployment.

## Remaining limitations

The controller is a single VM with a host-local lock, not distributed leader
election. Its dedicated service account has explicitly approved project-wide
editor access because the tested API rejected subnet-scoped permits. Private
signing and SSH keys remain on the VM. Existing connections are not
preserved. Both-gateway failure, upstream-only outages, conflicting controllers,
connection scale and sustained throughput were not live-tested. SSH host keys
were enrolled on first use against API-reported instance addresses; independent
console-based fingerprint verification was not performed.

Earlier controller events are in the local, untracked `failover-test.log`;
dedicated-controller events are in its systemd journal.
Terraform state and controller JSON configuration remain local and untracked.
