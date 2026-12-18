# VM NAT gateway

This folder contains a Terraform sandbox for testing outbound IPv4 access and
active/passive NAT failover for standalone VMs on Nebius. It deploys an
isolated VPC with one private test client, two NAT VMs with reserved public
IPs, and a dedicated failover controller VM.

## Architecture

```mermaid
flowchart LR
    subgraph vpc["Isolated VPC"]
        subgraph workers["Private client subnet"]
            client["Test client VM"]
        end
        attachment["Subnet route table<br/>One attached at a time"]
        tableA["Route table A<br/>Attached at deploy"]
        tableB["Route table B"]
        subgraph gateways["Gateway subnet with direct egress"]
            natA["NAT A<br/>Reserved public IP"]
            natB["NAT B<br/>Reserved public IP"]
            controller["Failover controller VM"]
        end
        metadata["Platform metadata and DNS"]
    end
    internet["Internet"]
    api["Nebius API"]

    client --> attachment
    client -->|"IPv4 link-local"| metadata
    attachment --> tableA --> natA --> internet
    attachment --> tableB --> natB --> internet
    controller -.->|"Private SSH probes"| client
    controller -.->|"Standby health check"| natA
    controller -.->|"Standby health check"| natB
    controller -.-> api
    api -.->|"Switch subnet attachment"| attachment
```

The client subnet starts on table A. Once configured, the controller checks
client egress and can switch the subnet between tables through the Nebius API.
Terraform ignores later attachment changes so it preserves the controller's
choice.

Both tables exclude `169.254.0.0/16` so link-local metadata and DNS stay on
the platform path. Both gateways also drop forwarded link-local traffic.
Keep catch-all routes through a NAT gateway out of both NAT tables.

Sources checked December 11, 2026:
- https://docs.nebius.com/vpc/routing/custom-nat-gateway
- https://docs.nebius.com/vpc/routing/manage
- `nebius vpc route create --help` and `nebius vpc route update --help`

## Which gateway should I use?

- Use the [Nebius default egress gateway](https://docs.nebius.com/vpc/routing/overview#default-egress-gateway)
  for standard outbound internet access.
- Use the [Kubernetes NAT gateway](../modules/k8s-nat-gateway/README.md) for
  Kubernetes-managed gateways behind an internal load balancer.
- Use this experimental VM NAT example for standalone VMs that need
  active/passive failover. Destinations must allowlist both reserved public IPs.
  Failover changes the source IP and can interrupt connections. Operators own
  patching and support.

## Deploy

Requires Terraform, Nebius CLI authentication, OpenSSH and Python 3. The lab uses
four `cpu-d3 / 2vcpu-8gb` VMs, four 50 GiB Network SSD boot disks, and three public
IPs. These resources incur charges until destroyed.

Set `project_id` and a narrow `admin_cidr` in an untracked `.tfvars` file.
`ssh_public_key_path` defaults to `~/.ssh/id_ed25519.pub`. SSH uses key-based
authentication; the gateways' host firewall allows it only from `admin_cidr`.
The controller also has private SSH access for fixed health probes.

Set `controller_project_editor_approved = true` only after approving the IAM
scope. The tested API rejected a subnet-scoped permit; this deployment grants
the controller service account **editor on the sandbox project**. That grants
more than route-update permission. Use a dedicated project, protect its signing
key, and review this boundary before adopting the example elsewhere.

```sh
terraform init
export TF_VAR_iam_token="$(nebius iam get-access-token)"
terraform plan -out=lab.tfplan
terraform apply lab.tfplan
terraform output -json lab
```

The token variable is ephemeral and sensitive; Terraform does not save it in
state or plans. Refresh the environment variable when the CLI token expires.

Read each instance with `nebius compute instance get --id INSTANCE_ID` to obtain
its assigned addresses. Verify SSH host-key fingerprints through a trusted
channel before adding them to known_hosts. The controller requires strict host
key checking, including on its jump hosts.

Create an untracked `lab.json` with this structure, using actual output values:

```json
{
  "subnet_id": "PRIVATE_SUBNET_ID",
  "client_private_ip": "PRIVATE_CLIENT_IP",
  "probe_url": "https://docs.nebius.com",
  "gateways": {
    "a": {"table_id": "TABLE_A_ID", "public_ip": "GATEWAY_A_PUBLIC_IP"},
    "b": {"table_id": "TABLE_B_ID", "public_ip": "GATEWAY_B_PUBLIC_IP"}
  }
}
```

Choose an approved HTTPS probe destination. Requests carry no credentials or
customer payload. A destination outage can resemble NAT failure, so the controller
also checks the standby's local forwarding configuration and access to the same
destination before switching.

```sh
python3 failover.py lab.json --interval 5 --failures 3 --cooldown 60
```

The command above is an optional foreground mode. Do not run it alongside the
dedicated controller below. Foreground mode probes through SSH jump hosts;
the dedicated VM reaches the client and gateways directly over private IPs.
SSH management failure does not count as a failed egress probe. After three
failed probes it checks the standby, then updates the subnet with its observed
resource version. An unknown route-table attachment is never overwritten.
It verifies recovery through subsequent client probes, waits at least 60 seconds
between switches, and does not automatically return to gateway A after recovery.

## Install the failover controller on a dedicated VM

The controller sits on the direct-egress subnet. Its API and management paths
stay available when either NAT gateway stops. Terraform creates the VM and IAM
resources; the following bootstrap installs the service. Use your laptop for
initial setup. Once enabled, the systemd service can fail over after you
disconnect. Run local commands from this directory. Replace uppercase values
with the deployment's actual IDs.
Verify and enroll the controller's host key before the first SSH/SCP command.

```sh
CONTROLLER_IP=$(terraform output -json controller | jq -r .public_ip)
CONTROLLER_PRIVATE_IP=$(terraform output -json controller | jq -r .private_ip)
SA_ID=$(terraform output -json controller | jq -r .service_account_id)
terraform output -json controller_config > controller-config.json
scp bootstrap-controller.sh failover.py controller.service controller-config.json \
  ubuntu@$CONTROLLER_IP:/tmp/
ssh ubuntu@$CONTROLLER_IP 'bash /tmp/bootstrap-controller.sh'
scp ubuntu@$CONTROLLER_IP:.config/vm-nat/iam-public.pem /tmp/nat-controller-public.pem
nebius iam auth-public-key create --parent-id "$PROJECT_ID" \
  --account-service-account-id "$SA_ID" \
  --data "$(cat /tmp/nat-controller-public.pem)" --expires-at "$KEY_EXPIRY" \
  --format json
```

Set `PROJECT_ID` to the Terraform project and `KEY_EXPIRY` to an approved future
RFC3339 timestamp. Save the returned public-key ID as `PUBLIC_KEY_ID`. The RSA
4096 private key is generated on the controller and must stay there. Configure
the service-account CLI profile on that VM:

```sh
~/.nebius/bin/nebius profile create nat-controller \
  --service-account-id "$SA_ID" --public-key-id "$PUBLIC_KEY_ID" \
  --private-key-file-path "$HOME/.config/vm-nat/iam-private.pem" \
  --parent-id "$PROJECT_ID"
~/.nebius/bin/nebius profile activate nat-controller
```

Set those three variables in the remote shell first. This profile uses its own
signing key, not the operator's login. Rotate the key before expiry.

Read the controller's `.ssh/id_ed25519.pub`. On each gateway and the private
client, copy `controller-probe.sh` and `install-probe-key.sh` to `/tmp` using the
operator's SSH access. Use a gateway as a jump host to reach the client. Then run:

```sh
sudo bash /tmp/install-probe-key.sh gateway "$CONTROLLER_SSH_PUBLIC_KEY" "$CONTROLLER_PRIVATE_IP"
# On the private client, use client instead of gateway.
```

The installed SSH key accepts connections only from the controller private IP,
disables forwarding, and runs only the fixed probe. Pin each private IP's SSH
host key in the controller's `~/.ssh/known_hosts`, verifying fingerprints through
a trusted channel. Do not disable strict host-key checking. The probe URL in
`controller-probe.sh` must match `controller-config.json`; changing JSON alone
does not change a forced-command probe.

Install and start the service on the controller:

```sh
sudo install -d /opt/vm-nat /etc/vm-nat
sudo install -m 644 /tmp/failover.py /opt/vm-nat/failover.py
sudo install -m 644 /tmp/controller-config.json /etc/vm-nat/config.json
sudo install -m 644 /tmp/controller.service /etc/systemd/system/vm-nat-controller.service
sudo systemctl daemon-reload
sudo systemctl enable --now vm-nat-controller
sudo journalctl -u vm-nat-controller -f
```

Confirm `healthy=True` before closing the operator session. Systemd restarts the
process after failure and starts it after reboot. Logs stay in the VM journal.
The five-second interval is a pause between checks, not an outage recovery SLA;
probe timeouts and API latency add to detection and recovery time.

## Limitations and release gates

- Local file locking prevents duplicate controllers on one operator machine;
  it is not distributed leader election. Run only one controller per subnet.
- The dedicated controller depends on SSH, its signing key and the Nebius API.
  It is a single management VM, not an HA control plane. Its outage leaves the
  existing route in place but prevents further automatic switches.
- The standby check verifies local rules and host egress, not a separate
  end-to-end forwarding path through that gateway before cutover.
- Existing connections may break at failover. There is no conntrack replication.
- Each gateway has a reserved public allocation. Both public IPs must be
  allowlisted. The allocations are managed separately from the VMs.
- Failover changes the whole subnet's route table. Keep additional non-NAT
  routes identical in both tables. Each table's NAT routes use its own gateway.
- This prototype handles IPv4 only. Local NAT setup runs at boot; the controller
  handles runtime forwarding failure by switching gateways, not repairing them.

## Validation

```sh
python3 -m unittest discover -s tests -v
terraform validate
terraform test
```

With each gateway active, verify that the private client receives its own
metadata ID, DNS resolves, and HTTPS uses the active gateway's reserved IP.
Check that no client metadata traffic reaches either gateway. See
[TEST-RESULTS.md](TEST-RESULTS.md) for the sandbox results.

In the disposable lab, first establish TCP and UDP baselines from the private
client. Disable forwarding on the active gateway, then test a stopped gateway.
Record detection time, API completion, first recovered client request and source
public IP. Test both directions, a failed standby, both gateways unavailable,
an unreachable probe destination and concurrent route edits. Restore forwarding
or restart the deliberately stopped test gateway after each experiment.

## Cleanup

Stop `vm-nat-controller.service`, delete its manually registered authentication
public key with `nebius iam auth-public-key delete --id PUBLIC_KEY_ID`, then run
`terraform destroy`. Stop any foreground controller too. Keep the local
Terraform state until cleanup completes. Never use this lab's controller against
a subnet containing unrelated workloads.
