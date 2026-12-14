# mk8s retains historical events after recovery. Do not abort a healthy group.
if .status.state == "RUNNING"
   and ((.status.target_node_count // 0) | tonumber) > 0
   and ((.status.ready_node_count // 0) | tonumber) >= ((.status.target_node_count // 0) | tonumber)
then []
else
  [(.status.events // [])[] | .last_occurrence // empty | select(
    (.code == "ComputeInstanceCreationFailed") or
    (.code == "ComputeInstanceOperationFailed" and .level == "ERROR") or
    ((.code == "NodeNotFound" or .code == "NodeProvisioningTimeout")
      and ((.message // "") | contains("STOPPED for longer than")))
  )]
end
