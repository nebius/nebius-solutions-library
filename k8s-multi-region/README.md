# Kubernetes fleet with Terragrunt

Terragrunt **1.2.1** orchestrates any number of configured clusters. Each generated
unit runs the existing `k8s-training` **Terraform** root directly, with its own
state. Regional resource definitions, provider configuration and existing
single-region resource addresses stay in that Terraform solution. Cluster names
are stable keys, independent of region; several clusters can share one region.

`terragrunt.stack.hcl` uses native `unit.expansion.for_each` over `clusters`.
`unit/terragrunt.hcl` passes merged inputs to regional Terraform and generates its
S3 backend. No separate Terraform fleet wrapper is required.

## Configure and review

Choose `training.tfvars.example`, `inference.tfvars.example` or
`runai-dynamo.tfvars.example`. Replace project/subnet/reservation identities and
protected file paths, then save the actual inputs outside Git. The profile's
`defaults` are shallow-merged with each cluster; nested objects are replaced as
whole objects. Terragrunt reads these HCL/JSON data files natively. Use absolute
paths for chart values, certificates and other protected files.
For the stack's default filename, copy the chosen profile to `terraform.tfvars`;
this local file is ignored.

Configure an existing versioned Nebius state bucket using
[`backend.hcl.example`](backend.hcl.example). Access keys remain in the operator's
environment/secret manager. Each state key is
`<K8S_FLEET_STATE_PREFIX>/<cluster-key>/terraform.tfstate`; the prefix defaults to
`k8s-fleet`. Native S3 lockfiles protect concurrent updates to each state.
Terraform/foundation owns the bucket; Terragrunt consumes it without bootstrapping
or changing bucket configuration.

Supply a **pinned Git source** containing `//k8s-training`. The double slash keeps
sibling `../modules` paths valid. Git fetches tracked source, excluding ignored
local state, credentials and backend files. Use a reviewed immutable commit
containing the regional inputs used by the selected profile.

From the repository root:

```sh
export K8S_FLEET_CONFIG=/secure/fleet.tfvars
export K8S_FLEET_BACKEND=/secure/backend.hcl
export K8S_TERRAFORM_SOURCE='git::https://github.com/nebius/nebius-solutions-library.git//k8s-training?ref=REPLACE_WITH_REVIEWED_COMMIT'
export K8S_FLEET_STATE_PREFIX=demo-fleet
# Supply native Nebius auth, TF_VAR_iam_token and S3 credentials separately.
terragrunt --working-dir=k8s-multi-region stack generate
terragrunt --working-dir=k8s-multi-region stack run -- plan
```

Generation expands all entries under `.terragrunt-stack/clusters/<key>`; it does
not provision infrastructure. Review plans and apply through the operator's
normal deployment process. For one cluster, run Terragrunt from its generated
unit directory. Do not source the regional `environment.sh` inside Terragrunt:
the fleet already supplies backend/project settings. Avoid ambient per-cluster
`TF_VAR_*` overrides when running several units together.

Keep each cluster entry until that cluster has been destroyed through its own
state. Removing an entry does not destroy its resources. Existing states require
a separately reviewed adoption/migration; no state operations or moved blocks
run automatically. Regional provider lockfiles and saved plans belong with the
operator's protected release records.

## Independently configured pools

Each cluster accepts the [regional pool inputs](../k8s-training/README.md#independently-configured-regional-pools).
Keep GPU list indices stable across updates. Each cluster uses one CPU node group,
configured through the existing flat CPU inputs. Autoscaling counts **nodes**,
not GPUs: two eight-GPU nodes provide sixteen GPUs. Capacity
reservations apply to regular GPU pools; Spot pools omit reservation settings.
Check the regional catalog, quotas and managed-image compatibility before deployment.

GPU and Network Operators use Nebius Marketplace, which selects their chart
versions. Supply custom YAML strings through `gpu_operator_values` and
`network_operator_values`. Keep `gpu_nodes_driverfull_image=true` to retain
Nebius's drivers, runtime and device plugin. GPU Operator is used only for
driverless nodes; the existing Marketplace device-plugin package supplies discovery.

## Run:ai workers

The Run:ai/Dynamo profile defines a CPU-only control unit and two worker units.
Set `control_cluster` to the control unit's key. Workers then obtain their
control-plane URL from its applied `runai_url` output. For a separately managed
control plane, omit `control_cluster` and supply each worker's `control_plane_url`.

Generate the stack and plan and apply the control unit first. The control unit
creates the Marketplace control plane and managed PostgreSQL. Check the deployed
Run:ai version matches the pinned worker chart before registration. Marketplace
slugs resolve the currently published packages.

Initially create each worker's endpoint and prerequisites with its own protected
Tunnel key files and `cluster_uid = ""`. Leave `runai.serving`, Dynamo, the NIM
Operator and OpenCost disabled during this stage. Register each worker's
`runai_url` through the native UI/API, then supply its UUID and fresh bootstrap
token file. Verify Connected and enable the chosen worker extensions. Set
`enable_dynamo` or `enable_nim_operator` to `false` to opt out independently.

To share a regular GPU pool with Slurm, enable the commented `slinky` block and
`enable_slinky` flag on a connected worker with an existing Run:ai project.
Pin a regional source that includes [Slinky](../modules/slinky/README.md).
Each enabled region has its own Slurm queue. Workers are non-preemptible by
default. Reserve room for inference when choosing the worker count or the
optional KEDA maximum. Leave these settings out of the fleet defaults.

The profile enables MK8s audit and Nebius Observability. Copy
[`runai-loki-values.yaml`](../k8s-training/runai-loki-values.yaml) to the supplied
absolute path for the monitoring worker. The profile creates a registry per
worker region. Select an existing registry with `regional_registry.existing_id`
where appropriate. Read `runai_connection` from each registered unit to attach
an application. Store its credentials separately. Model serving remains
cluster-local unless you supply public serving inputs and wildcard DNS/TLS.

References: [native stack expansion](https://docs.terragrunt.com/reference/hcl/blocks/#expansion),
[Terragrunt state backends](https://docs.terragrunt.com/features/units/state-backend/),
[Nebius Terraform state](https://docs.nebius.com/terraform-provider/store-terraform-state).
