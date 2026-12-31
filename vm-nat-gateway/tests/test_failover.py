import importlib.util
from pathlib import Path
import subprocess
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("failover", Path(__file__).parents[1] / "failover.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class FailoverTests(unittest.TestCase):
    def setUp(self):
        self.config = {"subnet_id": "subnet-test", "probe_url": "https://docs.nebius.com",
                       "gateways": {"a": {"table_id": "table-a"}, "b": {"table_id": "table-b"}}}

    def test_external_route_change_is_not_overwritten(self):
        with self.assertRaises(RuntimeError):
            module.active_gateway(self.config, {"spec": {"route_table_id": "operator-table"}})

    def test_active_table_detection(self):
        self.assertEqual(module.active_gateway(self.config, {"spec": {"route_table_id": "table-b"}}), "b")

    @patch.object(module, "api")
    def test_switch_uses_resource_version(self, api):
        module.switch(self.config, {"metadata": {"resource_version": "9"}}, "b")
        api.assert_called_once_with("vpc", "subnet", "update", "--id", "subnet-test",
                                    "--resource-version", "9", "--route-table-id", "table-b")

    @patch.object(module, "ssh")
    def test_management_failure_does_not_mean_nat_failure(self, ssh):
        ssh.return_value = subprocess.CompletedProcess([], 255)
        with self.assertRaises(RuntimeError):
            module.probe(self.config)

    @patch.object(module, "ssh")
    def test_second_management_path_works(self, ssh):
        ssh.side_effect = [subprocess.CompletedProcess([], 255), subprocess.CompletedProcess([], 0)]
        self.assertTrue(module.probe(self.config))

    @patch.object(module, "ssh")
    def test_curl_failure_is_forwarding_failure(self, ssh):
        ssh.return_value = subprocess.CompletedProcess([], 28)
        self.assertFalse(module.probe(self.config))

    @patch.object(module, "run")
    def test_controller_reaches_client_without_a_jump_host(self, run):
        self.config.update(direct_management=True, client_private_ip="10.0.0.3")
        self.config["gateways"]["a"].update(public_ip="192.0.2.1", management_ip="10.0.0.1")
        module.ssh(self.config, "a", "probe", client=True)
        args = run.call_args.args[0]
        self.assertIn("ubuntu@10.0.0.3", args)
        self.assertFalse(any("ProxyCommand" in arg for arg in args))

    @patch.object(module, "run")
    def test_controller_reaches_gateway_on_private_address(self, run):
        self.config["gateways"]["a"].update(public_ip="192.0.2.1", management_ip="10.0.0.1")
        module.ssh(self.config, "a", "probe")
        self.assertIn("ubuntu@10.0.0.1", run.call_args.args[0])


if __name__ == "__main__":
    unittest.main()
