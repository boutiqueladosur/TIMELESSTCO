#!/usr/bin/env bash
set -euo pipefail
umask 077
test -n "$TIMELESS_DB_URL"
test -n "$AGE_RECIPIENT"
test -n "$RUNNER_TEMP"
root="$(mktemp -d "$RUNNER_TEMP/timeless-plain.XXXXXX")"
trap 'rm -rf -- "$root"; rm -f -- "$RUNNER_TEMP/timeless-backup.tar"' EXIT
# Require a connection string for the intended Supabase project.
python - <<'PY'
import os
from urllib.parse import urlsplit, unquote, parse_qs
u = urlsplit(os.environ["TIMELESS_DB_URL"])
ref = "mwfmuzctogvzdttatfbh"
direct = u.hostname == "db." + ref + ".supabase.co"
pooler = (u.hostname or "").endswith(".pooler.supabase.com") and unquote(u.username or "").endswith("." + ref)
if u.scheme not in ("postgres", "postgresql") or not (direct or pooler):
    raise SystemExit("Unexpected database target")
query = parse_qs(u.query)
if set(query) - {"sslmode"} or query.get("sslmode", ["require"])[0] not in ("require", "verify-ca", "verify-full"):
    raise SystemExit("Use a TLS connection without host overrides")
PY
if ! docker run --rm -e TIMELESS_DB_URL -e PGSSLMODE=require postgres:17 \
  sh -c 'pg_dump --dbname="$TIMELESS_DB_URL" --format=custom --no-owner' \
  > "$root/database.dump" 2> "$root/dump.stderr"; then
  echo "Database dump failed; check connection and permissions securely." >&2
  exit 1
fi
rm "$root/dump.stderr"
docker run --rm -i postgres:17 pg_restore --list < "$root/database.dump" > /dev/null
python backup/timeless/storage_backup.py "$root/storage"
python backup/timeless/verify_storage.py "$root/storage"
tar -C "$root" -cf "$RUNNER_TEMP/timeless-backup.tar" database.dump storage
age -r "$AGE_RECIPIENT" -o "$RUNNER_TEMP/timeless-backup.tar.age" "$RUNNER_TEMP/timeless-backup.tar"
