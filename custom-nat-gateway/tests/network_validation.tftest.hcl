mock_provider "nebius" {}

override_resource {
  override_during = plan
  target          = nebius_vpc_v1_route_table.gateway_egress
  values          = { id = "vpcroutetable-e00r7z9vfxmg1bk99t" }
}

override_resource {
  override_during = plan
  target          = nebius_vpc_v1_route_table.nat_gateway_table
  values          = { id = "vpcroutetable-e00r7z9vfxmg1bk99v" }
}

override_resource {
  override_during = plan
  target          = nebius_vpc_v1_allocation.gateway_private_ip
  values          = { id = "vpcallocation-e00r7z9vfxmg1bk99s" }
}

variables {
  parent_id      = "project-e00r7z9vfxmg1bk99s"
  vpc_network_id = "vpcnetwork-e00r7z9vfxmg1bk99s"
  ssh_public_key = { key = "ssh-ed25519 test-key offline-test" }
}

override_data {
  target = data.nebius_vpc_v1_network.existing_network
  values = {
    id        = "vpcnetwork-e00r7z9vfxmg1bk99s"
    parent_id = "project-e00r7z9vfxmg1bk99s"
  }
}

run "matching_project" {
  command = plan

  assert {
    condition = (
      nebius_vpc_v1_subnet.gateway_subnet.route_table_id == nebius_vpc_v1_route.gateway_egress.parent_id &&
      nebius_vpc_v1_route.gateway_egress.next_hop.default_egress_gateway == true &&
      nebius_vpc_v1_subnet.private_subnet.route_table_id == nebius_vpc_v1_route.default_to_gateway.parent_id &&
      nebius_vpc_v1_route.default_to_gateway.next_hop.allocation.id == nebius_vpc_v1_allocation.gateway_private_ip.id &&
      nebius_vpc_v1_subnet.private_subnet.route_table_id != nebius_vpc_v1_subnet.gateway_subnet.route_table_id
    )
    error_message = "Only the workload subnet should route through the NAT VM. The gateway must have direct egress."
  }

  assert {
    condition     = length(nebius_compute_v1_instance.workload_vm) == 1
    error_message = "The default configuration must include a workload VM."
  }
}

run "gateway_only" {
  command = plan

  variables {
    deploy_test_vm = false
  }

  assert {
    condition     = length(nebius_compute_v1_instance.workload_vm) == 0
    error_message = "Gateway-only mode must not create a workload VM."
  }
}

run "wrong_project" {
  command = plan

  override_data {
    target = data.nebius_vpc_v1_network.existing_network
    values = {
      id        = "vpcnetwork-e00r7z9vfxmg1bk99s"
      parent_id = "project-e00r7z9vfxmg1bk99t"
    }
  }

  expect_failures = [terraform_data.network_validation]
}

run "missing_workload_cidrs" {
  command = plan

  override_resource {
    override_during = plan
    target          = nebius_vpc_v1_subnet.private_subnet
    values          = { id = "vpcsubnet-e00r7z9vfxmg1bk99s" }
  }

  # Terraform mocks leave computed nested pool lists empty.
  expect_failures = [nebius_compute_v1_instance.gateway_vm]
}
