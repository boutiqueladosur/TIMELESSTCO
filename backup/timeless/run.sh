#!/usr/bin/env bash
set -euo pipefail
umask 077
test -n "$TIMELESS_DB_URL"
test -n "$AGE_RECIPIENT"
test -n "$RUNNER_TEMP"
root="$(mktemp -d "$RUNNER_TEMP/timeless-plain.XXXXXX")"
trap 'rm -rf -- "$root"; rm -f -- "$RUNNER_TEMP/timeless-backup.tar"' EXIT
python backup/timeless/prepare_credentials.py "$root/credentials"
unset TIMELESS_DB_URL
image="postgres@sha256:2c8b5bd9fc09bfde001dd6a6f7cd19294a20be098d555b64c945a1de8a233a49"
if ! docker run --rm \
  --mount "type=bind,src=$root/credentials,dst=/run/timeless,readonly" \
  -e PGSERVICEFILE=/run/timeless/pg_service.conf -e PGPASSFILE=/run/timeless/pgpass \
  "$image" pg_dump --dbname=service=timeless --format=custom --no-owner \
  > "$root/database.dump" 2> "$root/dump.stderr"; then
  echo "Database dump failed; check connection and permissions securely." >&2
  exit 1
fi
rm -rf -- "$root/credentials"
rm "$root/dump.stderr"
docker run --rm -i "$image" pg_restore --list < "$root/database.dump" > /dev/null
python backup/timeless/storage_backup.py "$root/storage"
python backup/timeless/verify_storage.py "$root/storage"
tar -C "$root" -cf "$RUNNER_TEMP/timeless-backup.tar" database.dump storage
age -r "$AGE_RECIPIENT" -o "$RUNNER_TEMP/timeless-backup.tar.age" "$RUNNER_TEMP/timeless-backup.tar"
