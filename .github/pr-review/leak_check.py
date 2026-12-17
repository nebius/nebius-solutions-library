#!/usr/bin/env python3
"""Fail when a file holds the API key or a recognisable piece of it.

The key is read from LEAK_CHECK_VALUE (or ANTHROPIC_API_KEY). A file is a leak when, after
removing everything that is not a letter or a digit, it contains the key or any 16-character
piece of it, in the key's own order, reversed, as base64 or as hex. A missing key stops the run
(fail closed). The matched text is never printed. Uses no AI and no network.
Usage: leak_check.py FILE...   (files that do not exist are skipped)
"""
import base64
import os
import re
import sys

WINDOW = 16
MIN_KEY = 12


def norm(text):
    return re.sub(r"[^A-Za-z0-9]", "", text).lower()


def forms(secret):
    raw = secret.strip().encode()
    out = {secret.strip(), secret.strip()[::-1], base64.b64encode(raw).decode(),
           base64.urlsafe_b64encode(raw).decode(), raw.hex()}
    return {n for n in (norm(f) for f in out) if n}


def leaks(text, secret):
    haystack = norm(text)
    for form in forms(secret):
        w = min(WINDOW, len(form))
        if any(form[i:i + w] in haystack for i in range(len(form) - w + 1)):
            return True
    return False


def main(paths):
    secret = os.environ.get("LEAK_CHECK_VALUE") or os.environ.get("ANTHROPIC_API_KEY") or ""
    if len(secret.strip()) < MIN_KEY:
        print("leak check not configured: no API key value to check against", file=sys.stderr)
        return 2
    bad = []
    for p in paths:
        try:
            with open(p, encoding="utf-8", errors="replace") as fh:
                text = fh.read()
        except OSError:
            continue
        if leaks(text, secret):
            bad.append(p)
    if bad:
        print("possible API key in: %s" % ", ".join(bad), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
