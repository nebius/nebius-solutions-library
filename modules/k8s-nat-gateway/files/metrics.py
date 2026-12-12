"""Read-only NAT host metrics; no third-party Python dependencies."""

import os
from pathlib import Path
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


def collect(root=Path("/host"), now=None):
    now = time.time() if now is None else now
    lines = []

    def metric(name, value, kind="gauge", labels=""):
        if not any(line.startswith(f"# TYPE {name} ") for line in lines):
            lines.append(f"# TYPE {name} {kind}")
        lines.append(f"{name}{labels} {value}")

    def read(relative):
        return (root / relative).read_text().strip()

    # Missing health output is unknown, never implicitly healthy.
    healthy, timestamp, available = 0, 0, 0
    try:
        state, stamp = read("health/health").split()
        timestamp = int(stamp)
        if state not in ("healthy", "unhealthy", "checking") or timestamp < 0:
            raise ValueError("invalid health state")
        available = 1
        healthy = int(state == "healthy" and 0 <= now - timestamp <= 120)
    except (OSError, ValueError):
        pass
    metric("nebius_nat_health_available", available)
    metric("nebius_nat_healthy", healthy)
    metric("nebius_nat_health_timestamp_seconds", timestamp)

    for filename, suffix in (("nf_conntrack_count", "entries"), ("nf_conntrack_max", "limit")):
        try:
            metric(f"nebius_nat_conntrack_{suffix}", int(read(f"netfilter/{filename}")))
            metric(f"nebius_nat_collector_success", 1, labels=f'{{collector="{suffix}"}}')
        except (OSError, ValueError):
            metric(f"nebius_nat_collector_success", 0, labels=f'{{collector="{suffix}"}}')

    try:
        iface = read("health/interface")
        rows = read("net-dev").splitlines()[2:]
        values = next(row.split(":", 1)[1].split() for row in rows
                      if row.split(":", 1)[0].strip() == iface)
        if len(values) < 16:
            raise ValueError("incomplete net/dev row")
        for direction, offset in (("receive", 0), ("transmit", 8)):
            for suffix, column in (("bytes", 0), ("packets", 1), ("errors", 2), ("dropped", 3)):
                metric(f"nebius_nat_network_{direction}_{suffix}_total",
                       int(values[offset + column]), "counter")
        metric("nebius_nat_collector_success", 1, labels='{collector="network"}')
    except (OSError, ValueError, StopIteration):
        metric("nebius_nat_collector_success", 0, labels='{collector="network"}')
    return "\n".join(lines) + "\n"


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/metrics":
            self.send_error(404)
            return
        payload = collect().encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; version=0.0.4")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)


if __name__ == "__main__":
    ThreadingHTTPServer((os.environ["HOST_IP"], 19101), Handler).serve_forever()
