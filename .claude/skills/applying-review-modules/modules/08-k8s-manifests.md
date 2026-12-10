---
module: k8s-manifests
applies_to: any added or changed `.yaml` or `.yml` file that defines Kubernetes resources (a line `apiVersion:` with a `kind:`), and any `.tf` or `.tftpl` file whose added lines hold a manifest (`kubectl_manifest`, `kubernetes_manifest`, or a heredoc with `apiVersion:` and `kind:`)
---

# Kubernetes manifests

Judge the whole manifest, not only the changed lines: when the diff shows part of one, read the file in the base copy. Only what the PR adds counts: privileged workloads the repository already has (for example the InfiniBand ones) are not findings.

## Rules

### K8S-1
- level: warn
- open: no
- flag: a pod or container that gives itself node-level power: `privileged: true`, `hostPID: true`, `hostIPC: true`, `hostNetwork: true`, `allowPrivilegeEscalation: true`, or an added capability such as `SYS_ADMIN`, `NET_ADMIN` or `SYS_PTRACE`. A real need (InfiniBand, a debug pod) is fine when a comment says why and the access is limited to what is needed. A privileged workload that never ends (`sleep infinity`, `tail -f /dev/null`) and has no stated way to remove it is reported in the same finding.
- evidence: the exact lines.
- fix: drop what the workload does not need, use the one specific capability instead of `privileged`, and add a comment saying why it is needed and the command that removes it.

### K8S-2
- level: fail
- open: no
- flag: a `hostPath` volume of `/`, `/etc`, `/root`, `/var/lib/kubelet` or a container-runtime socket (`/var/run/docker.sock`, `/run/containerd/containerd.sock`) that is not mounted `readOnly: true`. It gives the pod write access to the node.
- evidence: the `hostPath` path line and the matching `volumeMounts` line.
- fix: mount only the directory that is needed and add `readOnly: true`, or use an `emptyDir` or a PersistentVolumeClaim.

### K8S-3
- level: warn
- open: no
- flag: a `ClusterRoleBinding` or `RoleBinding` to `cluster-admin`, or a `Role` or `ClusterRole` with `"*"` in `verbs`, `resources` or `apiGroups`.
- evidence: the binding or the rule lines.
- fix: grant only the verbs and resources the workload uses.

## Notes
A manifest embedded in a `.tf` file is also judged by the Terraform module for its Terraform parts; report a manifest problem once, under the rule here.
