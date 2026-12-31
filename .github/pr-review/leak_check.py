"""Detect fragments of the gateway key, including common encodings."""
import base64
import re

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
