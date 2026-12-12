resource "nebius_iam_v1_service_account" "controller" {
  parent_id   = var.project_id
  name        = "${var.name}-controller"
  description = "NAT failover controller; project editor approved explicitly"
}
resource "nebius_iam_v1_group" "controller" {
  parent_id = var.project_id
  name      = "${var.name}-controller"
}
resource "nebius_iam_v1_group_membership" "controller" {
  parent_id = nebius_iam_v1_group.controller.id
  member_id = nebius_iam_v1_service_account.controller.id
}
variable "controller_project_editor_approved" {
  description = "Explicit opt-in: Nebius requires project-wide editor for subnet route changes."
  type        = bool
  default     = false
}
resource "nebius_iam_v1_access_permit" "controller" {
  count       = var.controller_project_editor_approved ? 1 : 0
  parent_id   = nebius_iam_v1_group.controller.id
  resource_id = var.project_id
  role        = "editor"
}
resource "nebius_vpc_v1_allocation" "controller_private" {
  parent_id    = var.project_id
  name         = "${var.name}-controller-private"
  ipv4_private = { subnet_id = nebius_vpc_v1_subnet.gateways.id, cidr = "/32" }
}
resource "nebius_vpc_v1_allocation" "controller_public" {
  parent_id   = var.project_id
  name        = "${var.name}-controller-public"
  ipv4_public = { subnet_id = nebius_vpc_v1_subnet.gateways.id, cidr = "/32" }
}
resource "nebius_compute_v1_disk" "controller" {
  parent_id           = var.project_id
  name                = "${var.name}-controller"
  size_gibibytes      = 50
  type                = "NETWORK_SSD"
  source_image_family = { image_family = var.image_family }
}
resource "nebius_compute_v1_instance" "controller" {
  parent_id = var.project_id
  name      = "${var.name}-controller"
  resources = { platform = "cpu-d3", preset = "2vcpu-8gb" }
  boot_disk = { attach_mode = "READ_WRITE", existing_disk = { id = nebius_compute_v1_disk.controller.id } }
  network_interfaces = [{
    name              = "eth0"
    subnet_id         = nebius_vpc_v1_subnet.gateways.id
    ip_address        = { allocation_id = nebius_vpc_v1_allocation.controller_private.id }
    public_ip_address = { allocation_id = nebius_vpc_v1_allocation.controller_public.id }
  }]
  cloud_init_user_data = "#cloud-config\n${yamlencode({
    users = local.users
    write_files = [{
      path    = "/etc/systemd/system/controller-firewall.service"
      content = <<-UNIT
        [Unit]
        After=network-online.target
        Wants=network-online.target
        [Service]
        Type=oneshot
        ExecStart=/bin/sh -c 'iptables -A INPUT -i lo -j ACCEPT; iptables -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT; iptables -A INPUT -p udp --sport 67 --dport 68 -j ACCEPT; iptables -A INPUT -p tcp -s ${var.admin_cidr} --dport 22 -j ACCEPT; iptables -A INPUT -p icmp -j ACCEPT; iptables -P INPUT DROP'
        RemainAfterExit=yes
        [Install]
        WantedBy=multi-user.target
      UNIT
    }]
    runcmd = [["systemctl", "daemon-reload"], ["systemctl", "enable", "--now", "controller-firewall.service"]]
  })}"
  depends_on = [nebius_vpc_v1_route.direct]
}
output "controller" {
  value = {
    instance_id        = nebius_compute_v1_instance.controller.id
    service_account_id = nebius_iam_v1_service_account.controller.id
    public_ip          = split("/", nebius_vpc_v1_allocation.controller_public.status.details.allocated_cidr)[0]
    private_ip         = split("/", nebius_vpc_v1_allocation.controller_private.status.details.allocated_cidr)[0]
  }
}
output "controller_config" {
  value = {
    subnet_id         = nebius_vpc_v1_subnet.workers.id
    client_private_ip = split("/", nebius_compute_v1_instance.client.status.network_interfaces[0].ip_address.address)[0]
    direct_management = true
    probe_url         = "https://docs.nebius.com"
    gateways = { for key in local.gateways : key => {
      table_id      = nebius_vpc_v1_route_table.via[key].id
      public_ip     = split("/", nebius_vpc_v1_allocation.public[key].status.details.allocated_cidr)[0]
      management_ip = split("/", nebius_vpc_v1_allocation.gateway[key].status.details.allocated_cidr)[0]
    } }
  }
}
