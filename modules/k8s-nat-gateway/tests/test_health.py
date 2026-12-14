"""Run the rendered shell scripts with mocked host commands; no root required."""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest


TEMPLATE = Path(__file__).parents[1] / "files/nat-cloud-init.tftpl"


def script(name):
    text = TEMPLATE.read_text()
    block = text.split(f"  - path: /usr/local/lib/nebius-nat-gateway/{name}\n", 1)[1]
    content = block.split("    content: |\n", 1)[1].split("\n  - path:", 1)[0]
    return "\n".join(line[6:] for line in content.splitlines()) + "\n"


class HealthTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.state = self.root / "state"
        self.state.mkdir()
        (self.state / "interface").write_text("eth0\n")
        self.config = self.root / "config"
        self.config.write_text("WORKER_CIDRS='10.0.0.0/24'\n")
        self.env = dict(os.environ, PATH=f"{self.bin}:{os.environ['PATH']}", STATE=str(self.state))
        for name in ("health.sh", "verify.sh"):
            body = script(name).replace("/usr/local/lib/nebius-nat-gateway", str(self.bin))
            body = body.replace("/run/nebius-nat-gateway", str(self.state))
            body = body.replace("/etc/default/nebius-nat-gateway", str(self.config))
            self.command(name, body)
        self.command("ip", '#!/bin/sh\necho "default via 10.0.0.1 dev eth0"\n')
        self.command("sysctl", '''#!/bin/sh
case "$2" in
  *forwarding|net.ipv4.ip_forward)
    if [ -f "$STATE/forwarding-disabled" ]; then echo 0; else echo 1; fi ;;
  *) echo 0 ;;
esac
''')
        self.command("iptables", '#!/bin/sh\n[ ! -f "$STATE/rules-missing" ]\n')
        # A transparent timeout shim keeps these tests portable to macOS.
        # Production uses GNU timeout; the timeout-failure test overrides this.
        self.command("timeout", '#!/bin/sh\nshift\nexec "$@"\n')
        self.command("setup.sh", '''#!/bin/sh
echo repair >> "$STATE/repairs"
[ ! -f "$STATE/repair-fails" ] || exit 1
rm -f "$STATE/forwarding-disabled" "$STATE/rules-missing"
echo eth0 > "$STATE/interface"
''')

    def command(self, name, body):
        path = self.bin / name
        path.write_text(body)
        path.chmod(0o755)

    def run_health(self):
        return subprocess.run([str(self.bin / "health.sh")], env=self.env,
                              capture_output=True, text=True, timeout=5)

    def test_healthy_does_not_rewrite_rules(self):
        self.assertEqual(self.run_health().returncode, 0)
        self.assertFalse((self.state / "repairs").exists())
        self.assertTrue((self.state / "health").read_text().startswith("healthy "))

    def test_disabled_forwarding_is_repaired(self):
        (self.state / "forwarding-disabled").touch()
        self.assertEqual(self.run_health().returncode, 0)
        self.assertEqual((self.state / "repairs").read_text(), "repair\n")

    def test_missing_rules_are_repaired(self):
        (self.state / "rules-missing").touch()
        self.assertEqual(self.run_health().returncode, 0)
        self.assertEqual((self.state / "repairs").read_text(), "repair\n")

    def test_changed_interface_is_repaired(self):
        (self.state / "interface").write_text("old0\n")
        self.assertEqual(self.run_health().returncode, 0)
        self.assertEqual((self.state / "interface").read_text(), "eth0\n")

    def test_failed_repair_is_reported_and_retried(self):
        (self.state / "rules-missing").touch()
        (self.state / "repair-fails").touch()
        self.assertEqual(self.run_health().returncode, 1)
        self.assertTrue((self.state / "health").read_text().startswith("unhealthy "))
        (self.state / "repair-fails").unlink()
        self.assertEqual(self.run_health().returncode, 0)

    def test_successful_setup_must_pass_verification(self):
        (self.state / "rules-missing").touch()
        self.command("setup.sh", "#!/bin/sh\nexit 0\n")
        self.assertEqual(self.run_health().returncode, 1)

    def test_timeout_is_unhealthy(self):
        self.command("timeout", "#!/bin/sh\nexit 124\n")
        self.assertEqual(self.run_health().returncode, 1)
        self.assertTrue((self.state / "health").read_text().startswith("unhealthy "))

    def test_shell_syntax(self):
        for name in ("health.sh", "verify.sh", "setup.sh"):
            result = subprocess.run(["sh", "-n"], input=script(name), text=True,
                                    capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
