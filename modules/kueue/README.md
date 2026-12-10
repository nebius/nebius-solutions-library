# Kueue

Kueue holds jobs in a queue until quota is available. In `k8s-training`,
set `kueue.enabled = true` to install the controller and create a
`ResourceFlavor` for each GPU node group. Each flavor tells Kueue which nodes
a queue can use. Groups without a fabric use ordinary quota. Groups on an
InfiniBand fabric also use topology-aware scheduling (TAS).

## Set up a GPU queue

The [example queue](examples/topology-aware-gpu-queue.yaml) uses the NVIDIA
device plugin (`nvidia.com/gpu`). For `gb300.dra = true`, see
[GB300 with Dynamic Resource Allocation](#gb300-with-dynamic-resource-allocation).

1. **Choose a GPU node group.** List the flavors and the groups they select:

   ```bash
   kubectl get resourceflavors \
     -o 'custom-columns=FLAVOR:.metadata.name,NODE-GROUP:.spec.nodeLabels.nebius\.com/node-group-id'
   ```

   For GB300, the flavor name includes the logical rack key. For example,
   `nebius-gb300-rack-001` selects the node group for `rack-001`.

2. **Set the quota.** Copy the example and edit the flavor name and quotas.
   It starts with `nebius-gpu-0` and 16 GPUs across two 8-GPU B300 nodes.
   To see how much CPU, memory, and GPU capacity each node can provide:

   ```bash
   flavor=nebius-gpu-0  # Use your chosen flavor.
   group_id=$(kubectl get resourceflavor "$flavor" -o jsonpath='{.spec.nodeLabels.nebius\.com/node-group-id}')
   kubectl get nodes -l "nebius.com/node-group-id=$group_id" \
     -o 'custom-columns=NODE:.metadata.name,CPU:.status.allocatable.cpu,MEMORY:.status.allocatable.memory,GPUS:.status.allocatable.nvidia\.com/gpu'
   ```

   Add up CPU, memory, and GPU requests across all pods you want to run at the
   same time, including launchers and workers. If a job requests another resource,
   such as `ephemeral-storage`, add it to `coveredResources` and set its flavor quota.

3. **Apply your copy.** The `nebius-gpu` ClusterQueue holds the quota. The
   example labels the `kueue-training` namespace `kueue.nebius.com/managed: "true"`
   to enable Kueue admission there. Jobs use the quota through the `training` LocalQueue.

   ```bash
   kubectl apply -f ./topology-aware-gpu-queue.yaml
   ```

   To share the quota with another namespace, give it the same label and
   create a LocalQueue there that points to `nebius-gpu`.

## Submit a job

Kueue manages `batch/v1` Jobs by default. Set the namespace to `kueue-training` and add
`kueue.x-k8s.io/queue-name: training` to the Job's top-level `metadata.labels`.

**MPIJob.** Use `kubeflow.org/v2beta1` with MPI Operator v0.8.0 or newer.
For the [unified NCCL runner](../../k8s-training/k8s-runner-unified/README.md)
on B300, copy `nccl-test-template.yaml` and add the queue label to the MPIJob's
top-level `metadata.labels`.

On a fabric, workers can span tier-1 domains by default. To prefer one domain
for a multi-node MPIJob, add this to `spec.mpiReplicaSpecs.Worker.template.metadata.annotations`:

```yaml
kueue.x-k8s.io/podset-preferred-topology: topology.nebius.com/tier-1
```

With `preferred`, workers can still span domains if they do not fit in one.
If they must stay together, use `kueue.x-k8s.io/podset-required-topology`
with the same value. The job then waits until one domain can fit all workers.
Run the unified runner with `TEMPLATE` set to your copy and `NAMESPACE=kueue-training`.

**PyTorchJob.** To queue a legacy `kubeflow.org/v1` [PyTorchJob](https://kueue.sigs.k8s.io/v0.21/docs/tasks/run/kubeflow/pytorchjobs/) such as
[`gpu-soak-test`](../../k8s-training/gpu-soak-test/README.md), add
`kubeflow.org/pytorchjob` to the [chart's default frameworks](https://github.com/kubernetes-sigs/kueue/blob/v0.21.0/charts/kueue/templates/manager/_config.tpl#L66-L85).
In `kueue.helm_values`, set `managerConfig.structuredOverrides.integrations.frameworks`
to the complete list. Kueue stops managing job types you leave out.

## Placement on an InfiniBand fabric

Kueue 0.21 enables TAS by default. A node must
be Ready, schedulable, and have all four topology labels to contribute capacity
to its fabric flavor. Use the `group_id` from step 2 to check its nodes:

```bash
kubectl get nodes -l "nebius.com/node-group-id=$group_id" \
  -L topology.nebius.com/gpu-cluster-id,topology.nebius.com/tier-2,topology.nebius.com/tier-1,kubernetes.io/hostname
```

If a worker is missing a tier label, ask Nebius support to check its GPU-cluster
attachment and VM topology path.
[Nebius topology labels](https://docs.nebius.com/kubernetes/gpu/topology-aware-scheduling)

If the job needs more capacity than the group has available, it stays queued.
Scale up the group if you need more workers. A suspended job does not trigger
node autoscaling.

### Use plain GPU quota on a fabric

Create a flavor for the same node group and use it in a **separate ClusterQueue**.
Mixing plain and topology-aware flavors in the example queue would turn off
automatic TAS for jobs without a topology annotation. Replace
`<GPU_NODE_GROUP_ID>` with the ID for your chosen flavor from step 1.

```yaml
apiVersion: kueue.x-k8s.io/v1beta2
kind: ResourceFlavor
metadata:
  name: nebius-gpu-0-plain
spec:
  nodeLabels:
    nebius.com/node-group-id: "<GPU_NODE_GROUP_ID>"
  tolerations:
    - key: nvidia.com/gpu
      operator: Exists
      effect: NoSchedule
```

Split the group's available quota across the flavors and queues that share it.

## GB300 with Dynamic Resource Allocation

With `gb300.dra = true`, the GB300 NCCL job requests a GPU device claim and an
NVIDIA ComputeDomain channel. Map the GPU claim to quota and either map the
channel or explicitly exclude it from quota accounting. On a fabric, checking
device availability on each node also requires a Kueue feature gate. This combination has not been
validated with this recipe. [Kueue device claim setup](https://kueue.sigs.k8s.io/v0.21/docs/tasks/manage/setup_dra/)

## Remove Kueue or a fabric

**Disabling Kueue or destroying the cluster.** Finish or remove queued
workloads, then delete your LocalQueues and ClusterQueues before running Terraform.

If you keep the cluster, Kubernetes can recreate one or both aggregate roles
during uninstall. After the release is gone, check for leftovers (default names):

```bash
kubectl get clusterrole kueue-batch-admin-role kueue-batch-user-role --ignore-not-found --show-managed-fields \
  -o 'custom-columns=ROLE:.metadata.name,HELM-RELEASE:.metadata.annotations.meta\.helm\.sh/release-name,MANAGER:.metadata.managedFields[*].manager'
```

For each role with no Helm release and only `clusterrole-aggregation-controller`
as its manager, run `kubectl delete clusterrole <role-name>` before reinstalling.

**Removing a fabric.** Remove the affected flavors from your ClusterQueues
first. Kueue makes a flavor's `topologyName` immutable once set, so Terraform
must replace the flavor. Add one `-replace` flag per affected flavor to your
plan, for example `-replace='module.kueue[0].kubectl_manifest.resource_flavor["nebius-gpu-0"]'`.
Restore the queue references after applying the plan.
