---
module: k8s-manifests
applies_to: Kubernetes YAML, Helm templates, native Terraform resources, manifests and script heredocs
owner: Kubernetes maintainers
guideline: https://kubernetes.io/docs/concepts/security/pod-security-standards/
---

# K8s Manifests

### K8S-1 | active | suggestion

Inspect regular, init and ephemeral containers for privileged mode, escalation, host namespaces and added capabilities. Identify container, power, purpose and least privilege. Ask how temporary workloads stop and are removed. Check applicable admission policy separately.

Pass: A justified, limited GPU debug job has a deadline and cleanup.

Check: An init container adds SYS_ADMIN without a demonstrated need.

### K8S-2 | active | blocker

Match hostPath to each mount by volume name, resolve subPath and template conditions, and check direct and parent directory exposure of runtime sockets even on read-only mounts. Block only a demonstrated violation of an applicable confirmed policy. Ask for manual verification in Validation if exposure or policy is unknown. Prefer narrower paths or managed volumes.

Pass: An unrelated mount shares no volume name with the host path.

Check: A matching mount exposes a runtime socket forbidden by the applicable policy.

### K8S-3 | active | suggestion

Resolve subjects, roleRef, namespace, API groups, resources and verbs, including native Terraform RBAC. Distinguish broad rules or wildcards from effective grants. A RoleBinding is namespaced even for ClusterRole. Mark unknown role content unverified. Test narrower rights before rollout.

Pass: A narrowly scoped namespaced grant.

Check: A ClusterRoleBinding grants cluster-admin to a workload.
