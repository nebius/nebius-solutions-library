"""Local regression checks for the route set and the rendered gateway rules."""

from ipaddress import IPv4Network, collapse_addresses
import os
from pathlib import Path
import re
from string import Template
import subprocess
from tempfile import TemporaryDirectory
import unittest


MODULE = Path(__file__).resolve().parents[1]


class LinkLocalTests(unittest.TestCase):
    def test_nat_destinations_cover_exactly_the_non_link_local_addresses(self):
        source = (MODULE / "main.tf").read_text()
        block = re.search(r"nat_destination_cidrs = toset\(\[(.*?)\]\)", source, re.S)
        self.assertIsNotNone(block)
        routes = [IPv4Network(cidr) for cidr in re.findall(r'"([^"]+)"', block[1])]
        expected = IPv4Network("0.0.0.0/0").address_exclude(IPv4Network("169.254.0.0/16"))
        self.assertCountEqual(collapse_addresses(routes), expected)
        self.assertEqual(sum(route.num_addresses for route in routes), 2**32 - 2**16)

    def test_link_local_drops_precede_forwarding_accepts(self):
        source = (MODULE / "nat-setup.sh.tftpl").read_text()
        script = Template(source).safe_substitute(
            worker_cidrs="10.0.0.0/24 10.0.1.0/24",
            admin_cidr="192.0.2.1/32",
            controller_cidr="10.0.2.2/32",
        )
        with TemporaryDirectory() as tmp:
            stubs = {
                "ip": "echo 'default via 10.0.2.1 dev eth0'",
                "sysctl": "exit 0",
                "iptables": 'printf "%s\\n" "$*"\ncase "$*" in *" -C "*) exit 1;; esac',
            }
            for command, body in stubs.items():
                stub = Path(tmp) / command
                stub.write_text(f"#!/bin/sh\n{body}\n")
                stub.chmod(0o755)
            result = subprocess.run(
                ["/bin/sh", "-eu"],
                input=script,
                env={**os.environ, "PATH": tmp + os.pathsep + os.environ["PATH"]},
                capture_output=True,
                text=True,
                check=True,
            )

        commands = result.stdout.splitlines()
        rules = [line for line in commands if line.startswith("-w -A VM_NAT_FORWARD ")]
        self.assertEqual(rules[:2], [
            "-w -A VM_NAT_FORWARD -d 169.254.0.0/16 -j DROP",
            "-w -A VM_NAT_FORWARD -s 169.254.0.0/16 -j DROP",
        ])
        self.assertTrue(any(line.endswith("-j ACCEPT") for line in rules[2:]))
        self.assertIn("-w -I FORWARD 1 -j VM_NAT_FORWARD", commands)


if __name__ == "__main__":
    unittest.main()
