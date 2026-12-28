# Slurm on Kubernetes with Soperator - Installation Guide

Welcome! This guide will help you set up a Slurm cluster running on Kubernetes using Nebius Cloud.
The entire setup process is automated with Terraform, allowing you to deploy your cluster with a few commands.

## Why Run Slurm on Kubernetes?

Our solution offers several key benefits:

- **Effortless Scaling**: Add or remove nodes instantly without manual bootstrapping
- **Built-in High Availability**: Automatic pod restarts and self-healing capabilities
- **Unified Storage**: Shared root filesystem across all nodes - no more version sync headaches
- **Enhanced Security**: Isolated environments prevent accidental system breakage
- **Automated GPU Health Checks**: Regular NCCL tests ensure optimal GPU performance

## Prerequisites

Before starting, ensure you have these tools installed:

- [Terraform](https://developer.hashicorp.com/terraform/tutorials/aws-get-started/install-cli)
- [Nebius CLI](https://nebius.com/docs/cli/quickstart)
- [kubectl](https://kubernetes.io/docs/tasks/tools/)
- [jq](https://jqlang.github.io/jq/download/)
- coreutils:
  - macOS: `brew install coreutils`
  - Ubuntu: `sudo apt-get install coreutils`

## Installation Steps

### 1. Get Terraform Files

The recommended way: download and unpack [the latest release](https://github.com/nebius/nebius-solutions-library/releases?q=%22Soperator+Terraform+recipe%22&expanded=true):

```bash
tar -xvf soperator-tf-*.**.**-*.tar.gz
```

An alternative way: checkout a release git tag:

```bash
git fetch --all --tags && git checkout tags/soperator-[VERSION]
```

### 2. Create Your Installation Directory

Assuming you are in the repository root or unpacked directory.

```bash
cd soperator
export INSTALLATION_NAME=<your-name> # e.g. company name
mkdir -p installations/$INSTALLATION_NAME
cd installations/$INSTALLATION_NAME
cp -r ../example/* ../example/.* .
```

### 3. Set Up Your Environment

Set your `NEBIUS_TENANT_ID` and `NEBIUS_PROJECT_ID` in the `.envrc` file, then run:

```bash
source .envrc
```

This command loads environment variables and performs several important setup tasks:

- Authenticates with Nebius CLI and exports IAM token
- Creates/retrieves service account for Terraform
- Configures Object Storage access for the Terraform state
- Exports environment variables with resource IDs

Check that nebius CLI is authenticated:

```bash
nebius iam whoami
```

By default, `public_o11y_enabled` is true, so you need to either disable it or specify `nebius` CLI profile
for o11y. This option defines whether you want to collect all infra logs in nebius o11y or not.
By default, `soperator-telemetry` is used as a profile for public o11y setup. You can redefine it by setting
`NEBIUS_OLLY_PROFILE` variable.

`cpu-g1` uses ARM64 and defines seven presets with 6 GiB per vCPU, from `2vcpu-12gb` through `112vcpu-672gb`.
It is supported for login nodes with at least `16vcpu-96gb`; `cpu-g1` worker nodes are currently rejected. All workers
sharing a jail must use the same CPU architecture. Omitted login resources resolve to `cpu-g1` / `32vcpu-192gb` for
GB300 and `cpu-d3` / `16vcpu-64gb` for other workers. Explicit platform/preset values are preserved and checked for
compatibility with the workers' jail architecture.

GB300 login placement follows `slurm_login_on_worker_nodes`. With the default `null`, login pods and populate-jail stay
on GB300 workers, keeping the `gb300_login_pod_worker_reserve` deductions, while the login platform is not offered in
the cluster's region. `cpu-g1` is not yet listed in any region, so GB300 clusters currently keep this colocation, as
before. Once it is, GB300 clusters move to a dedicated ARM login node group that also populates the jail, and workers
regain the reserved capacity. Set `true` to keep colocation, or `false` to require dedicated ARM login nodes. AMD64
login platforms are rejected for GB300 because they cannot share the ARM jail. Changing placement does not rebuild a
populated jail, so verify the existing jail contains compatible binaries before switching.

Login `size` and `autoscaling` control pod replicas/HPA. Login VM autoscaling independently keeps at least one node and
allows up to 100, provisioning additional nodes for pending pods. CPU, memory, and disk requests retain Kubernetes and
sidecar reserves.

Soperator images default to Ubuntu 24.04. For a CPU-only cluster with an empty jail, set `ubuntu_version = "26.04"` to
select Ubuntu 26.04 for the Slurm containers and jail. This option is available in every supported region. Any GPU node
group, including one scaled to zero, requires Ubuntu 24.04. MK8s node images are configured separately.

The recipe pins a default CUDA version and lists the allowed versions for each Ubuntu release and platform.
See the [CUDA version map](modules/available_resources/platform.tf). Set `platform_cuda_versions` in `terraform.tfvars`
to override individual worker platforms with an allowed version. Omitted platforms use their pin. GPU workers select
the shared jail on mixed CPU/GPU clusters. Terraform rejects worker platforms that select different jail versions.

An existing jail keeps its installed OS when you change `ubuntu_version`. To migrate it, schedule downtime, drain jobs,
and back up the jail. Apply the new `ubuntu_version` with `maintenance = "downscaleAndOverwritePopulateJail"`.
This rebuilds the jail from the selected image and deletes files absent from that image. Wait for the new populate-jail
job to succeed, restore any required site data, then apply `maintenance = "none"` to resume service.

### 4. (Optional) Create Storage Infrastructure

Create a "jail" filesystem - a shared filesystem for all Slurm nodes.
It is called "jail" because it resembles [FreeBSD jail mechanism](https://en.wikipedia.org/wiki/FreeBSD_jail).

This step is required for those who want to persist their jail data after the cluster deletion.

Depending on the type of shared filesystem, it could be created in few ways:

| Filesystem type | Nebius Web UI | Nebius CLI | Terraform |
| :-------------- | :-----------: | :--------: | :-------: |
| Filestore       |      ✅       |     ✅     |    ✅     |
| WEKA            |      ❌       |     ✅     |    ✅     |

You can offload storage creation to the Terraform script instead,
but it will be deleted with the cluster unless you set `forbid_deletion = true` in the filesystem `spec`.

#### Filestore

![Create Filesystem 1](imgs/create_fs_1.png)
![Create Filesystem 2](imgs/create_fs_2.png)

> [!NOTE]
>
> - For storage > 2 TiB: Contact Nebius Support (in the web console) to enable multitablet functionality
> - Note down the filesystem ID for your terraform configuration
> - **Attaching an existing filesystem as a Jail will cause the cluster to overwrite data. Use submounts to avoid this behavior!**
>
> ![Create Filesystem 2](imgs/create_fs_3.png)

#### WEKA

WEKA deployment consumes more time and is not supported via Nebius Web UI yet.

There is a separate [WEKA module](./modules/weka/README.md) to simplify the creation of WEKA storages.
It is sourced in [weka.tf](./installations/example/weka.tf), and is disabled by default via `count = 0`.

In order to pre-create WEKA with this module:

1. Set `count = 1`
2. Provide specifications of the needed filesystems in `fs` block
3. Run `terraform apply -target module.weka` from your installation directory
4. Wait for the resources to be fully created, and get the IDs of the filesystems
5. Use the IDs as values for `existing.id` fields of `filesystem_jail` and `filesystem_jail_submounts`

The waiting step 4 could take more than Terraform timeout.
If that happens:

1. Wait for the requested filesystem to be ready in Nebius Web UI
2. See if Terraform is able to get fresh data for the requested resources with no replacements

    ```shell
    terraform plan -target module.weka
    ```

3. If Terraform requires replacement of the resources

    ```bash
    # Get list of resource paths 
    terraform state list module.weka
    # For each resource
    terraform state rm 'module.weka[0].nebius_compute_v1_filesystem.this["<fs.name>"]'
    terraform import 'module.weka[0].nebius_compute_v1_filesystem.this["<fs.name>"]' '<computefilesystem-ID>'
    # End for each
    ```

    Where:
    - `<fs.name>` is the name field of each filesystem specified in `fs` variable of the module.
    - `<computefilesystem-ID>` is the ID of particular filesystem obtained during `apply` stage, or via Nebius Web UI

4. If Terraform fails on the `import` stage with `Invalid provider configuration`

    Terraform doesn't perform targeted import and tries to validate the infrastructure.
    In order to bypass it,
    create `terraform_provider_override.tf` file inside your installation and add the following content there:

    ```terraform
    provider "kubernetes" {
      host                   = "https://127.0.0.1"
      cluster_ca_certificate = ""
    }
    
    provider "flux" {
      kubernetes = {
        host  = "https://127.0.0.1"
        token = "unused"
      }
    }
    
    provider "helm" {
      kubernetes {
        host  = "https://127.0.0.1"
        token = "unused"
      }
    }
    ```

    Comment out the `module "login_script"` section in `main.tf`.

    Re-run `terraform import` commands.

    Delete `terraform_provider_override.tf` file and un-comment `module "login_script"` section.

5. If nothing helps

    This is the last resort.

    ```bash
    terraform state rm module.weka
    ```

    Set `count = 0`.
    And simply use obtained IDs for `filesystem_jail` and `filesystem_jail_submounts` variables.

    This module's data won't be stored in Terraform state,
    only unused configuration will be stored as a code for the installation.

### 5. Configure Your Cluster

Configure rollout separately for each entry in `slurm_nodeset_workers`:

- `rolling_update_strategy`: `"slurmAwareRollingUpdate"` (default) coordinates worker updates and Kubernetes node drains
  with Slurm; `"rollingUpdate"` uses ordinary rolling updates. The Slurm-aware strategy requires a Soperator version
  whose NodeSet CRD and chart support it.
- `drain_timeout`: `"0s"` (default) waits indefinitely for graceful eviction of Kubernetes worker pods. Use a duration
  such as `"30m"` or `"2h"` to allow forced pod deletion after that time.

Every generated Slurm NodeSet and Kubernetes worker node group inherits the corresponding setting from its source
nodeset, including GB300 rack splits. Other Kubernetes node groups do not use this drain timeout.

Workers advertise `nodeType` in Slurm `Extra`: `ephemeral` when `ephemeral_nodes = true`, otherwise `static`.
The type is added alongside `ib_pod` and `ib_su`; existing Slurm `Features` are preserved.
After a worker registers with Slurm, select its type when submitting a job:

```bash
sbatch --extra='nodeType=static' --wrap='hostname'
sbatch --extra='nodeType=ephemeral' --wrap='hostname'
```

Edit `terraform.tfvars` with your requirements:

```hcl
# Name of the company. It is used for context name of the cluster in .kubeconfig file.
company_name = "<YOUR-COMPANY-NAME>"

# ...

# Use your manually created jail filesystem
filesystem_jail = {
  existing = {
    id = "computefilesystem-<YOUR-FILESYSTEM-ID>"
  }
}

# Or create the jail filesystem with Terraform and protect it from deletion
# filesystem_jail = {
#   spec = {
#     type                 = "NETWORK_SSD"
#     size_gibibytes       = 2048
#     block_size_kibibytes = 4
#     forbid_deletion      = true
#   }
# }

# ...

# Configuration of Slurm Worker node sets.
slurm_nodeset_workers = [{
  rolling_update_strategy = "slurmAwareRollingUpdate"
  drain_timeout           = "0s"
  size                    = <TOTAL_NODES_NUMBER> # Recommended value for soperator development is 2.
  max_unavailable_percent = 50
  resource = {
    platform = "gpu-b300-sxm" # For a CPU-only cluster, see https://docs.nebius.com/compute/virtual-machines/types.
    preset   = "8gpu-192vcpu-2768gb"
  }
  boot_disk = {
    type                 = "NETWORK_SSD"
    size_gibibytes       = 2048
    block_size_kibibytes = 4
  }
  gpu_cluster = {
    infiniband_fabric = "eu-west2-a" # B300 InfiniBand fabric in eu-west2.
  }
}]

# Add your SSH public key here to connect to the Slurm cluster. 
slurm_login_ssh_root_public_keys = [
  "ssh-rsa AAAAB3N... your-key"
]
```

`k8s_cluster_node_ssh_access_users` is for connecting to the K8S cluster itself.
You probably don't need this unless you want to manage the K8S cluster manually.
By default, SSH keys are added without public IP addresses.
Set `k8s_cluster_node_ssh_access_public_ip = true` to assign public IP addresses to K8S nodes.
If you previously relied on public IPs being created automatically when `k8s_cluster_node_ssh_access_users` was set,
add `k8s_cluster_node_ssh_access_public_ip = true` explicitly before the next apply.

> [!NOTE]
>
> - For large clusters: Use larger presets for CPU-only nodes
> - Adjust storage sizes based on your needs
> - Contact support to increase quotas if needed
> - Ensure SSH keys are added to the correct location

### 6. Deploy Your Cluster

#### 6.a. Init terraform

```bash
terraform init
```

#### 6.b. (Optional) Set Up Terraform Workspace

This is a required step if you want to have several Soperator clusters in one Terraform state storage.

```bash
terraform workspace list # Explore existing workspaces.
terraform workspace new <MY-CLUSTER-NAME>
```

#### 6.c. Deploy the Slurm Cluster

```bash
terraform apply
```

This will take ~40 min for a small GPU cluster (2 nodes with 8 GPUs each).

#### Upgrading to the 6.0 umbrella chart

This recipe requires Soperator 6.0.0 or later, including CI builds of those versions.
Terraform checks the chart version during planning.

Pro writes native child-chart settings under each component's `values` in
`terraform-fluxcd-values`. For every child HelmRelease, Flux reads the ConfigMap
generated by the umbrella first, then the additional sources in that release's
`spec.valuesFrom` order. A later source takes precedence for the keys it sets.
Maps merge recursively and a later list replaces the entire earlier list.

Set `prometheus_crds_enabled = false` to keep telemetry enabled while disabling
Prometheus CRD installation, discovery by the Soperator controller, and monitors
for the OpenTelemetry collectors, Soperator controller, in-cluster NFS, and GPU
Operator's DCGM exporter. NodeConfigurator, SoperatorChecks, sConfigController,
and Soperator's own DCGM exporter can still render a ServiceMonitor on 5.1.

Before upgrading an existing cluster:

1. Review customer settings in `soperator-fluxcd-values` and move legacy
   `overrideValues` to the component's native chart keys. Terraform preserves
   this user-managed ConfigMap.
   If it sets `nodeConfig.dynamic` for a NodeSet, move the value to
   `nodeConfig.extraTemplate` as plain JSON, without the outer quotes and the
   backslashes. The old key is ignored without an error.
2. Inspect the child references in `flux-system`, especially
   `victoria-metrics-operator`, `vm-logs`, `slurm-cluster`,
   `opentelemetry-collector-logs`, and `soperator-notifier`. If your VMStack
   ConfigMap sets `kube-state-metrics.extraArgs` or `collectors`, review its
   complete list against the new defaults, including the metric allowlist.
   If it sets `kube-state-metrics.vmScrape.spec.endpoints`, review both the
   endpoints and their taint metric drop rules. Include the rules you want in
   the customer ConfigMap.
   For public OTLP, keep the `terraform-opentelemetry-collector` reference
   with `valuesKey: collector-values.yaml` when supplying your own collector
   source list. It provides the regional endpoint and the logs project ID.
   For an existing public installation, the first apply registers cleanup for
   this ConfigMap. Keep public export enabled and the same ConfigMap name and
   Kubernetes context for that apply if Terraform should clean up the old
   ConfigMap on a later disable or rename. If you combine those changes in
   the first apply, the old ConfigMap needs manual cleanup.
   If a user previously set the Slack webhook in the umbrella's
   `notifier.values` over a Terraform-supplied webhook, move that override to a
   Secret in `flux-system`. Append it to the notifier's existing `valuesFrom`
   list so it takes precedence over `terraform-notifier-credentials`.
3. With `create_pvcs=false`, VictoriaLogs now uses `emptyDir`. If an earlier
   release created a PVC and you need its history, keep persistence enabled
   and preserve the installed storage settings.
4. Suspend the umbrella HelmRelease in `flux-system` before publishing the new
   chart and Terraform values. Terraform updates the watched values ConfigMap
   before updating the bootstrap release.
5. (Optional) While the umbrella is suspended, pause worker rollouts. Flux
   upgrades the operator before the NodeSets, and both change the worker Pods.
   Workers that run jobs restart once, after their jobs finish. An idle worker,
   or a worker whose job finishes between the two updates, can restart twice if
   the NodeSets are updated more than about 3 minutes after the operator. To
   avoid this, merge the following into `values.yaml` of the
   `soperator-fluxcd-values` ConfigMap:

   ```yaml
   soperator:
     values:
       controllerManager:
         manager:
           controllersEnabled:
             rollingupdate: false
   ```

   The pause works for NodeSets with
   `rolling_update_strategy = "slurmAwareRollingUpdate"`, which is the default.
   NodeSets with `"rollingUpdate"` are still updated right away. During the
   pause, Kubernetes node maintenance waits for the workers.
6. Resume the umbrella HelmRelease after the new chart and values are in place.
7. If you paused rollouts in step 5, wait until the `nodesets` HelmRelease in
   `flux-system` is ready at the new version and the worker StatefulSets use the
   new image. Then remove the override. Workers finish their running jobs and
   restart once. Do not leave the override in place: workers are not updated
   without this controller.

### 7. (Optional) Verify Kubernetes Setup

- List kubectl contexts to verify that the new cluster was added

    ```bash
    kubectl config get-contexts
    ```

    The new context should be named `nebius-<your-company-name>-slurm`.

- Set the new context if it is not the current one

    ```bash
    kubectl config use-context nebius-<your-company-name>-slurm
    ```

- Verify that you can list the pods in the cluster and there are no pods in the error state

    ```bash
    kubectl get pods --all-namespaces
    ```

- Verify all resources show green status in the console

### 8. Get Cluster Connection Details

Get the Slurm cluster IP address

```bash
export SLURM_IP=$(terraform state show module.login_script.terraform_data.lb_service_ip | grep 'input' | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | head -n 1)
ssh root@$SLURM_IP -i ~/.ssh/<private_key>
```

or connect using the login script:

```bash
./login.sh -k ~/.ssh/<private_key>
```

### 9. (Optional) Destroy the Cluster and Retain Terraform-Created Shared Filesystems

If Terraform created the shared filesystems from `spec` blocks,
and you want to delete the cluster while keeping the data,
first protect the filesystems and then remove only those retained filesystems from Terraform state before running
`terraform destroy`.

1. Enable deletion protection on each Terraform-created shared filesystem that must be retained (if not done yet).

    ```hcl
    # terraform.tfvars
    
    filesystem_jail = {
      spec = {
        # ...
        forbid_deletion      = true
      }
    }
    
    filesystem_jail_submounts = [{
      # ...
      spec = {
        # ...
        forbid_deletion      = true
      }
    }]
    
    # module "weka"
    
    fs = [{
        # ...
        forbid_deletion      = true
    }]
    ```

2. Apply the deletion-protection change before removing anything from state.

    ```bash
    terraform plan
    terraform apply
    ```

    Confirm the plan only updates deletion protection on the filesystems you intend to retain.

3. Record the retained filesystem IDs and the exact Terraform resource addresses.

    ```bash
    terraform state list | grep 'module.filesystem.nebius_compute_v1_filesystem\|module.weka\[0\].nebius_compute_v1_filesystem'
    terraform state show 'module.filesystem.nebius_compute_v1_filesystem.jail[0]'
    terraform state show 'module.filesystem.nebius_compute_v1_filesystem.jail_submount["data"]'
    ```

4. Back up the Terraform state according to your team's state-management process.

    For a local backup, store the state file securely because it may contain sensitive values.

    ```bash
    terraform state pull > terraform-state-before-retaining-filesystems.tfstate
    ```

5. Remove only the retained filesystems from Terraform state.

    This makes Terraform forget those filesystems so the cluster destroy does not try to delete them.

    ```bash
    terraform state rm 'module.filesystem.nebius_compute_v1_filesystem.jail[0]'
    terraform state rm 'module.filesystem.nebius_compute_v1_filesystem.jail_submount["data"]'
    terraform state rm 'module.weka[0].nebius_compute_v1_filesystem.this["<fs.name>"]'
    ```

    If you also created and want to retain controller spool or accounting filesystems,
    remove their resource addresses as well:

    ```bash
    terraform state rm 'module.filesystem.nebius_compute_v1_filesystem.controller_spool[0]'
    terraform state rm 'module.filesystem.nebius_compute_v1_filesystem.accounting[0]'
    ```

6. Verify the destroy plan before applying it.

    ```bash
    terraform plan -destroy
    ```

    Confirm that the retained `nebius_compute_v1_filesystem` resources are not listed for deletion.
    If a retained filesystem still appears in the destroy plan, stop and check the state addresses before continuing.

7. Destroy the remaining cluster resources.

    ```bash
    terraform destroy
    ```

To reuse the retained filesystems in a future cluster,
configure them as `existing` filesystems with the IDs recorded earlier.

```hcl
filesystem_jail = {
  existing = {
    id = "computefilesystem-<RETAINED-JAIL-ID>"
  }
}

filesystem_jail_submounts = [{
  name       = "data"
  mount_path = "/data"
  existing = {
    id = "computefilesystem-<RETAINED-DATA-ID>"
  }
}]
```

`forbid_deletion = true` prevents accidental provider-side deletion,
but removing the retained filesystems from Terraform state is what allows `terraform destroy` to complete
without trying to delete them.

## Backup permissions

Terraform creates a project group `${instance_name}-backup` with
`storage.object-editor` and `storage.viewer` access to the backup bucket only.

## (Optional) Test Your Installation

For the Pro recipe checks, see [test](./test/README.md).

To test a change to this recipe in the
[Soperator E2E workflow](https://github.com/nebius/soperator/actions/workflows/e2e_test.yml),
set `terraform_repo_ref` to the published recipe branch, and set
`soperator_build_branch` and `soperator_build_sha` to the published operator
build. The workflow provisions its own cluster from `installations/example`.

For a test cluster you have already created, use the acceptance runner from
the matching Soperator checkout:

```bash
go -C e2e build -o ../bin/acceptance ./cmd/acceptance
bin/acceptance run --kubectl-context <test-context> --slurm-cluster-name soperator --run-heavy --output-dir ./e2e-artifacts/pro
```

The heavy suite updates worker NodeSets and shared workloads. Run concurrent
suites on separate test clusters. See the
[acceptance runner guide](https://github.com/nebius/soperator/blob/main/e2e/README.md)
for scenario selection and reports.

## AppArmor provisioning

`use_default_apparmor_profile` (default `true`) loads `soperator-default` on every
Soperator node group through cloud-init and selects it for login and worker
containers by setting `slurmNodes.login.sshd.appArmorProfile` and
`slurmd.security.appArmorProfile` for each worker NodeSet. Other containers retain
their `unconfined` defaults. This works without SSH users or NVIDIA settings,
including on CPU workers. `bootcmd` replaces the profile at every boot and verifies enforce mode.
The policy is embedded in `modules/k8s/templates/cloud_init.yaml.tftpl`; its rules
are unchanged from the former SPO-managed profile.

Ubuntu node images must already provide AppArmor, securityfs, `apparmor_parser`,
and its `tunables/global` and `abstractions/base` includes before `bootcmd` runs.
No profile download or package installation is performed. Cloud-init reports an
error if the profile cannot be loaded. NVIDIA configuration remains GPU-only.

Deploy this recipe together with the Soperator release that uses
`soperator-default`. For an existing cluster, use a maintenance window and
recreate nodes with the new user-data before resuming protected workloads.
Updating Terraform alone does not guarantee updated user-data on existing VMs;
a reboot only reruns their available user-data. Remove old AppArmorProfile CRs
while SPO can still process their finalizers, then remove SPO. See the detailed
[AppArmor configuration and provisioning](https://github.com/nebius/soperator/blob/main/docs/apparmor.md).
Remove obsolete SPO version/resource overrides from installation configuration.
Future policy updates also require reprovisioning with the updated template.

Setting the option to `false` skips profile loading and sets login and worker
profiles to `unconfined`; it does not unload profiles from running nodes. Managed
Soperator and users of other provisioning systems must load the profile separately
before selecting it.

Run the [cloud-init regression tests](test/cloud-init/README.md) after changing the
loader or template. Actual boot and AppArmor enforcement still require Linux
acceptance checks.
