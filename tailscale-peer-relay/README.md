# Tailscale Peer Relay

This Terraform module deploys one or more Nebius VMs configured as Tailscale peer relay nodes. The common use cases for the peer-relay: https://tailscale.com/docs/features/peer-relay#use-cases

> Why to use the peer-relay? With the default VPC NAT behavior tailscale clients might struggle to establish the direct connection due to the failure on the [NAT traversal](https://tailscale.com/docs/reference/connection-types#how-tailscale-establishes-connections) to avoid it there are two potential workarounds:
>1) Setup the [Custom NAT](https://docs.nebius.com/vpc/routing/custom-nat-gateway#setting-up-a-custom-nat-gateway-for-subnets)
>2) Setup the tailscale [peer-relay server](https://tailscale.com/docs/features/peer-relay)

## Public docs
 - https://tailscale.com/blog/peer-relays-ga
 - https://tailscale.com/docs/features/peer-relay

## Prerequisites
- Create the tailscale-auth key https://tailscale.com/docs/features/access-control/auth-keys
- Put the key into Mysterybox within the project https://docs.nebius.com/mysterybox/secrets/create

## What `environment.sh` Creates

`environment.sh` prepares the Terraform backend and the IAM prerequisites. Besides the Object Storage bucket for the Terraform state and the service account used to access it, it also:

- Creates the **tenant-level** `mysterybox-payload-viewer` group, if it does not exist yet.
- Grants that group the `mysterybox.payload-viewer` role on the **whole project** (`NEBIUS_PROJECT_ID`), so any member of the group can read the payload of every MysteryBox secret in that project.

The relay service account created by Terraform is added to this group (see below). The group is shared: it is reused if it already exists and is not removed by `terraform destroy`.

## What This Module Creates

- `nebius_compute_v1_disk.tailscale-peer-relay-boot-disk[*]`
  - One 60 GiB `NETWORK_SSD` boot disk per relay instance.
- `nebius_compute_v1_instance.tailscale_peer_relay_instance[*]`
  - One VM per `tailscale.instance_count`.
  - Public IP attached on `eth0`.
  - Uses Ubuntu `ubuntu24.04-driverless` image family.
- `nebius_iam_v1_service_account.mysterybox-payload-reader-sa`
  - Service account used by relay instances to obtain the tailscale-auth key from the Mysterybox secret.
- `nebius_iam_v1_group_membership.mysterybox-sa-binding`
  - Adds that service account to the tenant-level `mysterybox-payload-viewer` group created by `environment.sh`.

## What Cloud-Init Configures

On first boot, cloud-init:

- Creates the SSH user and installs the provided public key.
- Installs Nebius CLI for the SSH user and creates a profile that authenticates through the instance metadata service.
- Reads a Tailscale auth key from MysteryBox secret payload (as the SSH user). The read is retried up to 10 times, 15 seconds apart, to give the service account's group membership time to propagate. If no key is returned after that, cloud-init stops with an error and the relay does not join the tailnet; see `/tmp/cloud-init.log`.
- Installs the requested Tailscale version.
- Enables `tailscaled`.
- Opens the firewall (`ufw`) for SSH, the configured relay port (`tailscale.relay_server_port`, UDP), `41641/udp` and `3478/udp`.
- Runs:
  - `tailscale up --auth-key=...`
  - `tailscale set --relay-server-port=<configured_port>`

## Required Inputs

- `tenant_id`
- `parent_id`
- `subnet_id`
- `ssh_public_key` (`key`)
- `tailscale.auth_mysterybox_secret_id`
- `tailscale.version`

## Optional Inputs

- `name_prefix` (default: `tailscale-peer-relay`) - prefix of the instance, boot disk and service account names. Set a unique value to deploy more than one relay set in the same project.
- `ssh_user_name` (default: `ubuntu`)
- `ssh_private_key_path` (default: `null`) - private key used by the `test_mode` checks; when unset the ssh-agent is used.
- `nebius_api_endpoint` (default: `api.nebius.cloud`)
- `nebius_cli_install_url` (default: `https://artifacts.nebius.cloud/cli/install.sh`)
- `tailscale.instance_count` (default: `1`)
- `tailscale.instance_platform` (default: `cpu-d3`) - make sure the platform is available in your region.
- `tailscale.instance_preset` (default: `4vcpu-16gb`)
- `tailscale.relay_server_port` (default: `40000`)

See full variable schema in [variables.tf](./variables.tf).

## Example `terraform.tfvars`

```hcl
ssh_user_name = "ubuntu"

ssh_public_key = {
  key = "ssh-ed25519 AAAA... user@example"
}

tailscale = {
  instance_count            = 2
  instance_platform         = "cpu-d3"
  instance_preset           = "8vcpu-32gb"
  version                   = "1.94.2"
  relay_server_port         = 40000
  auth_mysterybox_secret_id = "mbsec-xxxxxxxxxxxxxxxx"
}
```

## Deploy

1. Run `source environment.sh`
2. Initialize Terraform:

```bash
terraform init
```

3. Review plan:

```bash
terraform plan
```

4. Apply:

```bash
terraform apply
```

## Output

- `tailscale_peer_relay_instance_public_ips` - map of relay instance public IPs.

## Tests

[tests/main.tftest.hcl](./tests/main.tftest.hcl) deploys real relay instances and checks that cloud-init finished, `tailscaled` is running and the Nebius CLI is authenticated. It needs a MysteryBox secret with a valid Tailscale auth key, so it is **manual-only** and is not part of the CI matrix in `.github/workflows/terraform.yml`.

To run it, fill in `terraform.tfvars`, run `source environment.sh` and then:

```bash
terraform test
```

Set `ssh_private_key_path` if the key is not loaded into your ssh-agent.

## Notes

- If you change cloud-init logic, existing instances will not re-run cloud-init automatically; replace/recreate instances to apply those changes.
