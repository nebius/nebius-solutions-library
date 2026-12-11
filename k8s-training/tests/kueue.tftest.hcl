mock_provider "helm" {}
mock_provider "kubectl" {}

variables {
  gpu_node_groups_by_flavor = { nebius-gpu-0 = "test-gpu-group" }
}

run "flavor_references_topology" {
  command = plan
  module { source = "../modules/kueue" }

  variables { topology_name = "nebius-gpu-topology" }

  assert {
    condition     = yamldecode(one(kubectl_manifest.topology).yaml_body).metadata.name == var.topology_name
    error_message = "Expected a Topology with the configured name."
  }

  assert {
    condition     = try(yamldecode(kubectl_manifest.resource_flavor["nebius-gpu-0"].yaml_body).spec.topologyName, null) == var.topology_name
    error_message = "The ResourceFlavor must reference the configured Topology."
  }
}

run "plain_flavor_without_topology" {
  command = plan
  module { source = "../modules/kueue" }

  assert {
    condition     = length(kubectl_manifest.topology) == 0
    error_message = "Expected no Topology for a plain flavor."
  }

  assert {
    condition     = !contains(keys(yamldecode(kubectl_manifest.resource_flavor["nebius-gpu-0"].yaml_body).spec), "topologyName")
    error_message = "The plain ResourceFlavor must omit spec.topologyName."
  }
}
