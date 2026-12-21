"""Classify pg_dump/Docker errors without printing connection details."""
from pathlib import Path
import sys


def classify(raw):
    text = raw.lower()
    rules = (
        ("client_server_version_mismatch", ("server version mismatch", "aborting because of server version mismatch")),
        ("password_not_supplied", ("no password supplied",)),
        ("password_authentication_failed", ("password authentication failed",)),
        ("network_unreachable", ("network is unreachable", "no route to host")),
        ("dns_resolution_failed", ("could not translate host name", "name or service not known")),
        ("connection_timeout", ("connection timed out", "timeout expired", "connection timeout")),
        ("connection_refused", ("connection refused",)),
        ("database_permission_denied", ("permission denied for", "must be owner of")),
        ("tls_error", ("certificate verify failed", "ssl error", "ssl connection has been closed", "server does not support ssl")),
        ("credentials_file_access", ("could not open password file", "could not find service file", "definition of service")),
        ("container_error", ("error response from daemon", "unable to find image", "pull access denied")),
    )
    for code, patterns in rules:
        if any(pattern in text for pattern in patterns):
            return code
    return "unclassified"


if __name__ == "__main__":
    try:
        with Path(sys.argv[1]).open("rb") as source:
            raw = source.read(65536).decode("utf-8", errors="replace")
        code = classify(raw)
    except (OSError, IndexError):
        code = "diagnostic_unavailable"
    print(f"Database dump failed: {code}", file=sys.stderr)
