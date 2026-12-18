# Optional Slurm on a Run:ai worker

Enable this once per connected Kubernetes worker cluster. It installs the Slinky
1.3.0 CRDs and operator in `slinky`, then a Slurm 26.05 controller, internal
REST service and one compute NodeSet in an existing Run:ai project namespace.
Run:ai schedules the worker pods. Slurm schedules jobs in the `all` partition.
The module creates no project, user, external login endpoint or GPU node group.

Use a cluster without an existing Slinky installation. It needs a default storage
class for controller state and permission to run privileged `slurmd` pods.
Use a trusted project and an on-demand node pool shared with inference.
Size each worker for a whole host on that pool. The stock operator places at
most one Slurm worker per host. Verify the project quota and leave headroom
for inference. For example, on four one-GPU hosts, cap Slurm at three workers
to leave one GPU for inference.

Add this to the regional worker inputs after Run:ai registration.

```hcl
enable_slinky = true
slinky = {
  project_namespace = "runai-hpc"
  node_selector     = { "runai.nebius/pool" = "serving" }
  workers           = 1
  gpus_per_worker   = 1
}
```

Use the usual reviewed Terraform plan for installation. Both counts default to
one. Set `gpus_per_worker = 0` with a CPU selector for a CPU-only test.
Slurm workers have low scheduling priority and are non-preemptible within
Run:ai quota. Higher-priority inference can win free capacity. Active jobs
finish before their workers drain and release GPUs. A Spot VM can still be
interrupted by the cloud provider.

## Change capacity

In manual mode, resize the NodeSet directly. Set the target to zero to return
all workers after their jobs finish. Keep the desired baseline in Terraform.

```sh
kubectl -n runai-hpc scale nodeset.slinky.slurm.net/slurm-worker-compute --replicas=0
```

For automatic resizing, install KEDA and ensure Prometheus Operator discovers
ServiceMonitors in the project namespace. Add the following inside `slinky`,
replacing the original `workers` setting. Set `service_monitor_labels` inside
`autoscaling` if your Prometheus installation requires a release label.

```hcl
workers = 0
autoscaling = {
  max_workers    = 3
  prometheus_url = "http://prometheus-operated.runai.svc.cluster.local:9090"
}
```

KEDA owns the replica count between `workers` and `max_workers`. Every 15 seconds
it checks busy nodes plus the largest minimum node count among pending jobs
that are not held. Scale-down uses a 90-second cooldown and stabilization window.
Only the workers can reach zero. The controller stays available to accept jobs.
Keep the Prometheus endpoint local to this cluster and verify the ScaledObject
reports Ready before relying on automatic scaling.

## Verify

As a cluster administrator, check the NodeSet in Run:ai and submit a short job
from the controller. Use an existing authorized Slurm client for normal access.
For CPU testing omit `--gres=gpu:1` and replace `nvidia-smi` with `hostname`.

```sh
kubectl -n runai-hpc get nodesets.slinky.slurm.net,pods
kubectl -n runai-hpc exec slurm-controller-0 -c slurmctld -- sinfo -N -o '%N %t %G'
kubectl -n runai-hpc exec slurm-controller-0 -c slurmctld -- srun -N1 --gres=gpu:1 nvidia-smi
```

Before disabling the component, stop submissions, finish jobs and check that
no other Slurm clusters rely on its cluster-wide CRDs. Review controller PVC
retention separately.

See [NVIDIA's Run:ai integration](https://docs.nvidia.com/run-ai/self-hosted/v3.0/documentation/tutorials/training-tutorials/deploying-slurm),
[Slurm GPU configuration](https://slinky.schedmd.com/slurm-operator/release-1.3/installation.html)
and [Slinky autoscaling](https://slinky.schedmd.com/slurm-operator/release-1.3/usage/autoscaling.html).
