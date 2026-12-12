#!/usr/bin/env python3
"""Single-writer NAT failover controller for a dedicated management host."""

import argparse
import fcntl
import json
import logging
from pathlib import Path
import shlex
import subprocess
import time


def run(argv, timeout=30):
    return subprocess.run(argv, capture_output=True, text=True, timeout=timeout)


def api(*args):
    result = run(["nebius", *args, "--format", "json", "--no-browser", "--auth-timeout", "10s"], 90)
    if result.returncode:
        raise RuntimeError(result.stderr.strip())
    return json.loads(result.stdout)


def active_gateway(config, subnet):
    table = subnet.get("spec", {}).get("route_table_id")
    matches = [name for name, gateway in config["gateways"].items() if gateway["table_id"] == table]
    if len(matches) != 1:
        raise RuntimeError("Subnet attachment is not one of the two managed tables; refusing to change it")
    return matches[0]


def ssh(config, gateway, command, client=False):
    options = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=5",
               "-o", "StrictHostKeyChecking=yes"]
    target = config["gateways"][gateway]
    destination = "ubuntu@" + target.get("management_ip", target["public_ip"])
    if client and config.get("direct_management"):
        destination = "ubuntu@" + config["client_private_ip"]
    elif client:
        # ProxyCommand carries the same strict host-key and timeout settings.
        proxy = shlex.join(["ssh", *options, "-W", "%h:%p", destination])
        options += ["-o", "ProxyCommand=" + proxy]
        destination = "ubuntu@" + config["client_private_ip"]
    return run(["ssh", *options, destination, command], 25)


def probe(config):
    command = "curl -4fsS --connect-timeout 3 --max-time 8 -o /dev/null " + shlex.quote(config["probe_url"])
    # Distinguish an unreachable probe VM from a failed forwarding test.
    for gateway in config["gateways"]:
        result = ssh(config, gateway, command, client=True)
        if result.returncode != 255:
            return result.returncode == 0
    raise RuntimeError("Private probe VM unreachable over both management paths; no failover")


def standby_ready(config, gateway):
    command = (
        "test \"$(sysctl -n net.ipv4.ip_forward)\" = 1 && "
        "sudo iptables -t nat -C POSTROUTING -j VM_NAT && "
        "sudo iptables -C FORWARD -j VM_NAT_FORWARD && "
        "curl -4fsS --connect-timeout 3 --max-time 8 -o /dev/null "
        + shlex.quote(config["probe_url"])
    )
    return ssh(config, gateway, command).returncode == 0


def switch(config, snapshot, target):
    # Resource-version checking rejects concurrent subnet edits.
    return api("vpc", "subnet", "update", "--id", config["subnet_id"],
               "--resource-version", str(snapshot["metadata"]["resource_version"]),
               "--route-table-id", config["gateways"][target]["table_id"])


def monitor(config, interval, threshold, cooldown):
    failures = 0
    last_switch = float("-inf")
    previous = None
    while True:
        try:
            subnet = api("vpc", "subnet", "get", "--id", config["subnet_id"])
            active = active_gateway(config, subnet)
            if active != previous:
                failures = 0
                previous = active
            healthy = probe(config)
            failures = 0 if healthy else failures + 1
            logging.info("active=%s healthy=%s consecutive_failures=%s", active, healthy, failures)
            if failures >= threshold and time.monotonic() - last_switch >= cooldown:
                standby = next(name for name in config["gateways"] if name != active)
                if not standby_ready(config, standby):
                    logging.error("Standby %s is not ready; keeping current route", standby)
                else:
                    switch(config, subnet, standby)
                    last_switch = time.monotonic()
                    failures = 0
                    logging.warning("Switched subnet from %s to %s; waiting for data-plane verification", active, standby)
        except (RuntimeError, subprocess.TimeoutExpired, KeyError, ValueError) as error:
            failures = 0
            logging.error("Controller check failed; re-reading routing on next iteration: %s", error)
        time.sleep(interval)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("config", type=Path)
    parser.add_argument("--interval", type=int, default=5)
    parser.add_argument("--failures", type=int, default=3)
    parser.add_argument("--cooldown", type=int, default=60)
    args = parser.parse_args()
    if min(args.interval, args.failures, args.cooldown) < 1:
        parser.error("Intervals and thresholds must be positive")
    config = json.loads(args.config.read_text())
    if len(config["gateways"]) != 2:
        parser.error("Exactly two gateways required")
    if not config["probe_url"].startswith("https://"):
        parser.error("Use a trusted HTTPS probe endpoint")
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    # Single writer on this host. This is not a distributed HA controller.
    lock_dir = Path.home() / ".cache" / "nebius-vm-nat"
    lock_dir.mkdir(parents=True, exist_ok=True, mode=0o700)
    with (lock_dir / (config["subnet_id"] + ".lock")).open("w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            parser.error("Another local controller already owns this subnet")
        monitor(config, args.interval, args.failures, args.cooldown)


if __name__ == "__main__":
    main()
