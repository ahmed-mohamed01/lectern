#!/usr/bin/env python3
"""Scramble the private server's address for a release build.

    LECTERN_SERVER=https://books.example.com python3 scripts/fork/scramble_server.py

prints the value for `--dart-define=LECTERN_HOME=...`, which
lib/services/fork/home_server.dart reads back. The address comes from the
environment, not an argument, so it stays out of process lists and CI logs.

This hides the address from a text search of the APK. It is not encryption:
the app can read it, so a determined person can too.
"""

import base64
import os
import sys
from urllib.parse import urlsplit

KEY_LENGTH = 16


def scramble(address, key):
    data = address.encode()
    mixed = bytes(
        b ^ key[i % KEY_LENGTH] ^ ((i * 31 + 7) & 0xFF) for i, b in enumerate(data)
    )
    return base64.urlsafe_b64encode(key + mixed).decode().rstrip("=")


def clean(value):
    """The address with its scheme, or exit: a bad one would ship a release
    whose login screen cannot reach anything. Never prints the value."""
    value = value.strip().rstrip("/")
    if "://" not in value:
        value = f"https://{value}"
    url = urlsplit(value)
    if url.scheme != "https" or not url.hostname or "." not in url.hostname:
        raise SystemExit("LECTERN_SERVER is not an https address.")
    if url.path or url.username or url.query or url.fragment or any(c.isspace() for c in value):
        raise SystemExit("LECTERN_SERVER must be only the server's address.")
    return value


if __name__ == "__main__":
    if not os.environ.get("LECTERN_SERVER", "").strip():
        sys.exit("LECTERN_SERVER is empty.")
    print(scramble(clean(os.environ["LECTERN_SERVER"]), os.urandom(KEY_LENGTH)))
