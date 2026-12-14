"""Regression tests for the exact jq filter used by the live CI watchdog."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import textwrap
import unittest


FILTER = Path(__file__).resolve().parents[2] / ".github/scripts/fatal-node-events.jq"


class ProvisioningEventsTests(unittest.TestCase):
    def classify(self, events, **status):
        result = subprocess.run(
            ["jq", "-c", "-f", str(FILTER)],
            input=json.dumps({"status": {"state": "PROVISIONING", **status,
                                         "events": [{"last_occurrence": e} for e in events]}}),
            text=True, capture_output=True, check=True,
        )
        return json.loads(result.stdout)

    def test_current_capacity_failure_is_reported_with_details(self):
        event = {
            "code": "ComputeInstanceOperationFailed", "level": "ERROR",
            "error": {"code": 8, "details": [{"code": "NotEnoughResources",
                                               "retry_type": "NOTHING"}]},
        }
        self.assertEqual(self.classify([event]), [event])

    def test_current_and_legacy_stopped_node_events(self):
        for code in ("NodeProvisioningTimeout", "NodeNotFound"):
            with self.subTest(code=code):
                event = {"code": code, "message": "Node is missing while instance is STOPPED for longer than 20m0s"}
                self.assertEqual(self.classify([event]), [event])

    def test_legacy_creation_failure(self):
        event = {"code": "ComputeInstanceCreationFailed"}
        self.assertEqual(self.classify([event]), [event])

    def test_normal_progress_is_not_fatal(self):
        self.assertEqual(self.classify([
            {"code": "WaitingForNodeRef", "level": "INFO"},
            {"code": "ComputeInstanceStopped", "level": "INFO"},
            {"code": "NodeProvisioningTimeout", "message": "Waiting for a running instance"},
            {"code": "ComputeInstanceOperationFailed", "level": "WARN"},
        ]), [])

    def test_missing_events_are_not_fatal(self):
        self.assertEqual(self.classify([]), [])

    def test_recovered_group_ignores_historical_failure(self):
        event = {"code": "ComputeInstanceCreationFailed"}
        self.assertEqual(self.classify([event], state="RUNNING", target_node_count="2", ready_node_count="2"), [])

    def test_partially_ready_group_still_reports_failure(self):
        event = {"code": "ComputeInstanceCreationFailed"}
        self.assertEqual(self.classify([event], state="RUNNING", target_node_count="2", ready_node_count="1"), [event])


class CISelectionTests(unittest.TestCase):
    def select(self, files, skip):
        workflow = (FILTER.parents[1] / "workflows/terraform.yml").read_text()
        block = workflow.split("        run: |\n", 1)[1].split("\n  terraform-format:", 1)[0]
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "outputs"
            result = subprocess.run(
                ["bash", "-euo", "pipefail", "-c", textwrap.dedent(block)],
                env={**os.environ, "ALL_CHANGED_FILES": files, "SKIP_GPU_TESTS": str(skip).lower(),
                     "GITHUB_OUTPUT": str(output), "GITHUB_STEP_SUMMARY": str(Path(directory) / "summary")},
                text=True, capture_output=True, check=True,
            )
            values = dict(line.split("=", 1) for line in output.read_text().splitlines())
            return json.loads(values["solutions"]), values["skip_gpu_tests"], result.stdout

    def test_full_suite_remains_the_default(self):
        solutions, skip, _ = self.select("modules/k8s-nat-gateway/files/metrics.py", False)
        self.assertEqual(solutions, ["k8s-training", "wireguard", "bastion", "dsvm"])
        self.assertEqual(skip, "false")

    def test_skip_keeps_other_live_solutions(self):
        solutions, skip, log = self.select("modules/k8s-nat-gateway/files/metrics.py", True)
        self.assertEqual(solutions, ["wireguard", "bastion", "dsvm"])
        self.assertEqual(skip, "true")
        self.assertIn("::warning::", log)

    def test_k8s_only_skip_still_selects_plan_tests(self):
        solutions, skip, _ = self.select("k8s-training/main.tf", True)
        self.assertEqual(solutions, [])
        self.assertEqual(skip, "true")

    def test_label_does_not_affect_unrelated_changes(self):
        solutions, skip, _ = self.select("wireguard/main.tf", True)
        self.assertEqual(solutions, ["wireguard"])
        self.assertEqual(skip, "false")


if __name__ == "__main__":
    unittest.main()
