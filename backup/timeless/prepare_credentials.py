"""Write restricted libpq service and password files for the backup container."""
import os
from pathlib import Path
import re
import sys
from urllib.parse import parse_qs, unquote, urlsplit


class ConfigurationError(ValueError):
    """A safe, predefined diagnostic code. Never contains the connection URI."""


def prepare(uri, directory):
    if not isinstance(uri, str) or not uri:
        raise ConfigurationError("missing_database_url")
    if any(c.isspace() or c == "\0" for c in uri) or re.search(r"%(?![0-9a-fA-F]{2})", uri):
        raise ConfigurationError("invalid_uri_encoding")
    try:
        url = urlsplit(uri)
        port = url.port if url.port is not None else 5432
    except ValueError:
        raise ConfigurationError("invalid_uri") from None
    ref = "mwfmuzctogvzdttatfbh"
    host = url.hostname or ""
    user = unquote(url.username or "")
    password = unquote(url.password or "")
    database = unquote(url.path.removeprefix("/"))
    direct = host == f"db.{ref}.supabase.co"
    pooler = host.endswith(".pooler.supabase.com") and user.endswith("." + ref)
    query = parse_qs(url.query, keep_blank_values=True)
    if url.scheme not in ("postgres", "postgresql") or url.netloc.count("@") != 1 or url.fragment:
        raise ConfigurationError("invalid_uri")
    if not (direct or pooler):
        raise ConfigurationError("unexpected_project")
    if port != 5432:
        raise ConfigurationError("session_port_required")
    mode = query.get("sslmode", ["require"])
    if set(query) - {"sslmode"} or len(mode) != 1 or mode[0] not in ("require", "verify-ca", "verify-full"):
        raise ConfigurationError("invalid_tls_or_options")
    if not all(re.fullmatch(r"[A-Za-z0-9_.-]+", v) for v in (host, user, database)):
        raise ConfigurationError("unsupported_connection_field")
    if not password or any(c in password for c in "\r\n\0"):
        raise ConfigurationError("invalid_password_encoding")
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
        prepare(os.environ.get("TIMELESS_DB_URL"), sys.argv[1])
    except ConfigurationError as error:
        sys.exit(f"Database configuration error: {error}")
    except OSError as error:
        sys.exit(f"Database credential file error: errno={error.errno}")
    except Exception:
        sys.exit("Database configuration error: unexpected_error")
