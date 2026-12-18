"""Write restricted libpq service and password files for the backup container."""
import os
from pathlib import Path
import re
import sys
from urllib.parse import parse_qs, unquote, urlsplit


def prepare(uri, directory):
    url = urlsplit(uri)
    ref = "mwfmuzctogvzdttatfbh"
    host = url.hostname or ""
    user = unquote(url.username or "")
    password = unquote(url.password or "")
    database = unquote(url.path.removeprefix("/"))
    port = url.port or 5432
    direct = host == f"db.{ref}.supabase.co"
    pooler = host.endswith(".pooler.supabase.com") and user.endswith("." + ref)
    query = parse_qs(url.query, keep_blank_values=True)
    if (url.scheme not in ("postgres", "postgresql") or not (direct or pooler)
            or port != 5432 or url.fragment or set(query) - {"sslmode"}):
        raise ValueError("Unexpected connection target")
    mode = query.get("sslmode", ["require"])
    if len(mode) != 1 or mode[0] not in ("require", "verify-ca", "verify-full"):
        raise ValueError("TLS required")
    if not all(re.fullmatch(r"[A-Za-z0-9_.-]+", v) for v in (host, user, database)):
        raise ValueError("Unsupported connection field")
    if not password or any(c in password for c in "\r\n\0"):
        raise ValueError("Unsupported password")
    root = Path(directory)
    root.mkdir(mode=0o700)
    def write_private(name, value):
        fd = os.open(root / name, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as output:
            output.write(value)
    def escape(value):
        return value.replace("\\", "\\\\").replace(":", "\\:")
    write_private("pg_service.conf",
                  f"[timeless]\nhost={host}\nport={port}\ndbname={database}\n"
                  f"user={user}\nsslmode={mode[0]}\n")
    write_private("pgpass", ":".join(map(escape, (host, str(port), database, user, password))) + "\n")


if __name__ == "__main__":
    try:
        prepare(os.environ["TIMELESS_DB_URL"], sys.argv[1])
    except Exception:
        sys.exit("Invalid database connection configuration.")
