"""Check the NAT destination set without credentials or cloud access.

The mocked Terraform test checks that these CIDRs are wired to the LB routes.
This test checks their address coverage rather than repeating the expected list.
"""

import ipaddress
from itertools import combinations
from pathlib import Path
import re
import unittest


MODULE = Path(__file__).resolve().parents[2] / "modules/k8s-nat-gateway/main.tf"


class NatRouteCoverageTests(unittest.TestCase):
    def test_all_ipv4_except_link_local(self):
        source = MODULE.read_text()
        blocks = re.findall(
            r"worker_nat_destination_cidrs\s*=\s*toset\(\[(.*?)\]\)",
            source,
            re.DOTALL,
        )
        self.assertEqual(len(blocks), 1, "Expected one NAT destination set")
        cidrs = re.findall(r'"([^"\n]+)"', blocks[0])
        self.assertTrue(cidrs, "NAT destination set must not be empty")
        networks = [ipaddress.IPv4Network(cidr) for cidr in cidrs]
        excluded = ipaddress.IPv4Network("169.254.0.0/16")
        for network in networks:
            self.assertFalse(network.overlaps(excluded), f"{network} routes link-local traffic through NAT")
        for left, right in combinations(networks, 2):
            self.assertFalse(left.overlaps(right), f"Overlapping NAT routes: {left}, {right}")
        self.assertEqual(
            sum(network.num_addresses for network in networks),
            2**32 - excluded.num_addresses,
            "NAT routes must cover all remaining IPv4 addresses without gaps",
        )


if __name__ == "__main__":
    unittest.main()
