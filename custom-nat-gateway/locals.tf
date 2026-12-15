locals {
  ssh_public_key = var.ssh_public_key.key != null ? var.ssh_public_key.key : (
    fileexists(pathexpand(var.ssh_public_key.path)) ? file(pathexpand(var.ssh_public_key.path)) : null
  )

  workload_cidrs = sort(distinct(flatten([
    for pool in coalesce(nebius_vpc_v1_subnet.private_subnet.status.ipv4_private_pools, []) : coalesce(pool.cidrs, [])
  ])))

  # Share the host scripts and CIDRs, but leave the kubelet boot hook to MK8s.
  nat_files = yamldecode(templatefile("${path.module}/../modules/k8s-nat-gateway/files/nat-cloud-init.tftpl", {
    worker_cidrs = local.workload_cidrs
  })).write_files
}
