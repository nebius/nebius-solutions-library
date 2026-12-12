import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

MODULE = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("metrics", MODULE / "files/metrics.py")
metrics = importlib.util.module_from_spec(spec)
spec.loader.exec_module(metrics)


class MetricsTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.put("health/health", "healthy 1000")
        self.put("health/interface", "eth0")
        self.put("netfilter/nf_conntrack_count", "80")
        self.put("netfilter/nf_conntrack_max", "100")
        self.put("net-dev", "header\nheader\n eth0: 100 2 3 4 0 0 0 0 200 5 6 7 0 0 0 0\n")

    def put(self, name, value):
        p = self.root / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(value)

    def test_counters_and_conntrack(self):
        output = metrics.collect(self.root, now=1010)
        for expected in ("nebius_nat_healthy 1", "nebius_nat_conntrack_entries 80",
                         "nebius_nat_network_receive_bytes_total 100",
                         "nebius_nat_network_transmit_dropped_total 7"):
            self.assertIn(expected, output)

    def test_unknown_or_stale_health_never_healthy(self):
        for value in ("healthy 1", "healthy 2000", "unhealthy 1000", "checking 1000", "bad", "healthy nan"):
            with self.subTest(value=value):
                self.put("health/health", value)
                self.assertIn("nebius_nat_healthy 0", metrics.collect(self.root, now=1010))

    def test_missing_files_report_failure_not_zero_usage(self):
        (self.root / "health/health").unlink()
        (self.root / "netfilter/nf_conntrack_count").unlink()
        (self.root / "net-dev").unlink()
        output = metrics.collect(self.root, now=1010)
        self.assertIn("nebius_nat_health_available 0", output)
        self.assertIn('nebius_nat_collector_success{collector="entries"} 0', output)
        self.assertIn('nebius_nat_collector_success{collector="network"} 0', output)
        self.assertNotIn("nebius_nat_conntrack_entries ", output)

    def test_missing_interface(self):
        self.put("health/interface", "eth1")
        self.assertIn('nebius_nat_collector_success{collector="network"} 0', metrics.collect(self.root))

    def test_dashboard_queries_match_exported_metrics(self):
        import re
        dashboard = json.loads((MODULE / "observability/dashboard.json").read_text())
        self.assertEqual(len({p["id"] for p in dashboard["panels"]}), len(dashboard["panels"]))
        output = metrics.collect(self.root, now=1010)
        for panel in dashboard["panels"]:
            for target in panel["targets"]:
                for name in re.findall(r"nebius_nat_[a-z_]+(?=\{)", target["expr"]):
                    self.assertIn(name, output)

    def test_error_counters_are_queried_separately(self):
        # rate() removes metric names; one regex query would collide on node labels.
        dashboard = json.loads((MODULE / "observability/dashboard.json").read_text())
        panel = next(p for p in dashboard["panels"] if p["id"] == 5)
        self.assertEqual(len(panel["targets"]), 4)
        self.assertEqual(len({t["refId"] for t in panel["targets"]}), 4)
        for target in panel["targets"]:
            self.assertNotIn("__name__", target["expr"])


if __name__ == "__main__":
    unittest.main()
