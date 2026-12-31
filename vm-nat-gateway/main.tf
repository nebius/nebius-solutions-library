terraform {
  required_version = ">= 1.10.0"
  required_providers {
    nebius = {
      source  = "nebius/nebius"
      version = "~> 0.6"
    }
  }
}

variable "iam_token" {
  type      = string
  sensitive = true
  ephemeral = true
}

provider "nebius" { token = var.iam_token }

variable "project_id" { type = string }
variable "admin_cidr" {
  type = string
  validation {
    condition     = can(cidrnetmask(var.admin_cidr)) && try(tonumber(split("/", var.admin_cidr)[1]) >= 24, false)
    error_message = "Use a narrow IPv4 management CIDR (/24 or smaller)."
  }
}
variable "name" { default = "vm-nat-failover-lab" }
variable "ssh_public_key_path" { default = "~/.ssh/id_ed25519.pub" }
variable "image_family" { default = "ubuntu24.04-cuda13.0" }

locals {
  gateways = toset(["a", "b"])
  users = [{
    name                = "ubuntu"
    sudo                = "ALL=(ALL) NOPASSWD:ALL"
    shell               = "/bin/bash"
    ssh_authorized_keys = [trimspace(file(pathexpand(var.ssh_public_key_path)))]
  }]
  worker_cidrs = flatten([for pool in nebius_vpc_v1_subnet.workers.status.ipv4_private_pools : pool.cidrs])

  # Nebius custom routes have no next hop for local metadata or DNS.
  # Use 16 CIDRs to cover IPv4 outside 169.254.0.0/16 and leave link-local traffic on its native path.
  nat_destination_cidrs = toset([
    "0.0.0.0/1",
    "128.0.0.0/3",
    "160.0.0.0/5",
    "168.0.0.0/8",
    "169.0.0.0/9",
    "169.128.0.0/10",
    "169.192.0.0/11",
    "169.224.0.0/12",
    "169.240.0.0/13",
    "169.248.0.0/14",
    "169.252.0.0/15",
    "169.255.0.0/16",
    "170.0.0.0/7",
    "172.0.0.0/6",
    "176.0.0.0/4",
    "192.0.0.0/2",
  ])
  nat_routes = merge([
    for gateway in local.gateways : {
      for cidr in local.nat_destination_cidrs :
      "${gateway}:${cidr}" => { gateway = gateway, cidr = cidr }
    }
  ]...)
}

resource "nebius_vpc_v1_network" "lab" {
  parent_id = var.project_id
  name      = var.name
}

resource "nebius_vpc_v1_route_table" "direct" {
  parent_id  = var.project_id
  network_id = nebius_vpc_v1_network.lab.id
  name       = "${var.name}-direct"
}
resource "nebius_vpc_v1_route" "direct" {
  parent_id   = nebius_vpc_v1_route_table.direct.id
  name        = "internet"
  destination = { cidr = "0.0.0.0/0" }
  next_hop    = { default_egress_gateway = true }
}
resource "nebius_vpc_v1_subnet" "gateways" {
  parent_id          = var.project_id
  name               = "${var.name}-gateways"
  network_id         = nebius_vpc_v1_network.lab.id
  route_table_id     = nebius_vpc_v1_route_table.direct.id
  ipv4_private_pools = { use_network_pools = true }
  ipv4_public_pools  = { use_network_pools = true }
}
resource "nebius_vpc_v1_allocation" "gateway" {
  for_each     = local.gateways
  parent_id    = var.project_id
  name         = "${var.name}-${each.key}-private"
  ipv4_private = { subnet_id = nebius_vpc_v1_subnet.gateways.id, cidr = "/32" }
}
resource "nebius_vpc_v1_route_table" "via" {
  for_each   = local.gateways
  parent_id  = var.project_id
  name       = "${var.name}-via-${each.key}"
  network_id = nebius_vpc_v1_network.lab.id
}
resource "nebius_vpc_v1_allocation" "public" {
  for_each    = local.gateways
  parent_id   = var.project_id
  name        = "${var.name}-${each.key}-public"
  ipv4_public = { subnet_id = nebius_vpc_v1_subnet.gateways.id, cidr = "/32" }
}
resource "nebius_vpc_v1_route" "via" {
  for_each    = local.nat_routes
  parent_id   = nebius_vpc_v1_route_table.via[each.value.gateway].id
  name        = "internet-${replace(each.value.cidr, "/", "-")}"
  destination = { cidr = each.value.cidr }
  next_hop    = { allocation = { id = nebius_vpc_v1_allocation.gateway[each.value.gateway].id } }
}
resource "nebius_vpc_v1_subnet" "workers" {
  parent_id          = var.project_id
  name               = "${var.name}-private"
  network_id         = nebius_vpc_v1_network.lab.id
  route_table_id     = nebius_vpc_v1_route_table.via["a"].id
  ipv4_private_pools = { use_network_pools = true }
  # The controller owns this attachment after initial creation.
  lifecycle { ignore_changes = [route_table_id] }
  depends_on = [nebius_vpc_v1_route.via]
}
resource "nebius_compute_v1_disk" "boot" {
  for_each            = toset(["a", "b", "client"])
  parent_id           = var.project_id
  name                = "${var.name}-${each.key}"
  size_gibibytes      = 50
  type                = "NETWORK_SSD"
  source_image_family = { image_family = var.image_family }
}
resource "nebius_compute_v1_instance" "gateway" {
  for_each  = local.gateways
  parent_id = var.project_id
  name      = "${var.name}-${each.key}"
  resources = { platform = "cpu-d3", preset = "2vcpu-8gb" }
  boot_disk = { attach_mode = "READ_WRITE", existing_disk = { id = nebius_compute_v1_disk.boot[each.key].id } }
  network_interfaces = [{
    name              = "eth0"
    subnet_id         = nebius_vpc_v1_subnet.gateways.id
    ip_address        = { allocation_id = nebius_vpc_v1_allocation.gateway[each.key].id }
    public_ip_address = { allocation_id = nebius_vpc_v1_allocation.public[each.key].id }
  }]
  cloud_init_user_data = "#cloud-config\n${yamlencode({
    users = local.users
    write_files = [
      { path = "/usr/local/sbin/nat-setup", permissions = "0755", content = templatefile("${path.module}/nat-setup.sh.tftpl", {
        worker_cidrs    = join(" ", local.worker_cidrs), admin_cidr = var.admin_cidr
        controller_cidr = nebius_vpc_v1_allocation.controller_private.status.details.allocated_cidr
      }) },
      { path = "/etc/systemd/system/vm-nat.service", content = "[Unit]\nAfter=network-online.target\nWants=network-online.target\n[Service]\nType=oneshot\nExecStart=/usr/local/sbin/nat-setup\nRemainAfterExit=yes\n[Install]\nWantedBy=multi-user.target\n" }
    ]
    runcmd = [["systemctl", "daemon-reload"], ["systemctl", "enable", "--now", "vm-nat.service"]]
  })}"
  depends_on = [nebius_vpc_v1_route.direct]
}
resource "nebius_compute_v1_instance" "client" {
  parent_id            = var.project_id
  name                 = "${var.name}-client"
  resources            = { platform = "cpu-d3", preset = "2vcpu-8gb" }
  boot_disk            = { attach_mode = "READ_WRITE", existing_disk = { id = nebius_compute_v1_disk.boot["client"].id } }
  network_interfaces   = [{ name = "eth0", subnet_id = nebius_vpc_v1_subnet.workers.id, ip_address = {} }]
  cloud_init_user_data = "#cloud-config\n${yamlencode({ users = local.users })}"
}
output "lab" {
  value = {
    subnet_id = nebius_vpc_v1_subnet.workers.id
    gateways = { for key in local.gateways : key => {
      instance_id   = nebius_compute_v1_instance.gateway[key].id
      allocation_id = nebius_vpc_v1_allocation.gateway[key].id
      table_id      = nebius_vpc_v1_route_table.via[key].id
    } }
    client_id = nebius_compute_v1_instance.client.id
  }
}
