"""Reject unsafe inputs or results. No scanner diagnostics go to Actions."""
import os
import re
import subprocess
from pathlib import Path

from leak_check import leaks, MIN_KEY

# Supplement Gitleaks with service-specific formats and identifiers. A match
# withholds publication for human triage. It is not proof of a policy violation.
SENSITIVE = re.compile(
    r"\b(?:AKIA|ABIA|ACCA)[0-9A-Z]{16}|gh[pousr]_[\w]{30,}|github_pat_[\w]{30,}"
    r"|\b(?:sk-|ne1|nbt_|xox[abprs]-)[\w.-]{12,}|\b[\w-]{8,}\.atlasv1\.[\w-]{8,}"
    r"|-----BEGIN [A-Z ]*PRIVATE KEY-----|eyJ[\w-]{10,}\.[\w-]{10,}\.[\w-]{10,}"
    r"""|(?i:\b(?:[\w-]*token|[\w-]*password|secret|api[_-]?key|secret_access_key|private_key|client-key-data)["']?\s*[:=]\s*["']?(?!os\.environ|var\.|local\.|data\.|secrets\.)[\w+/.=-]{10,})"""
    r"|[\w.+-]{1,64}@[\w.-]+\.[a-zA-Z]{2,}\b"
)
PRIVATE_ID = re.compile(r"\b[a-z][a-z0-9-]*-e0[a-z0-9]{14,24}\b|\b(?:\d{1,3}\.){3}\d{1,3}\b")


def scan(data, *, output=False, gateway=False):
    text = data.decode("utf-8", errors="replace")
    if gateway:
        key = os.environ.get("LEAK_CHECK_VALUE") or os.environ.get("ANTHROPIC_API_KEY", "")
        if len(key.strip()) < MIN_KEY or leaks(text, key):
            raise ValueError("gateway check failed")
    if SENSITIVE.search(text) or (output and PRIVATE_ID.search(text)):
        raise ValueError("sensitive content")
    external_scan(data)


def external_scan(data):
    subprocess.run(["gitleaks", "stdin", "--redact", "--ignore-gitleaks-allow", "--no-banner"],
                   input=data, check=True, env={"PATH": os.environ["PATH"]}, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def required(path):
    path = Path(path)
    if not path.is_file() or path.is_symlink():
        raise ValueError("missing input")
    data = path.read_bytes()
    if not data.strip():
        raise ValueError("empty input")
    return data
