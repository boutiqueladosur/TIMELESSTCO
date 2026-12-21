#!/usr/bin/env bash
# Synthetic data only. Never accepts a remote database URL or private key.
set -euo pipefail
umask 077
tmp="$(mktemp -d)"
container=""
cleanup() {
  if test -n "$container"; then docker rm -f "$container" >/dev/null 2>&1 || true; fi
  rm -rf -- "$tmp"
}
trap cleanup EXIT
image="postgres@sha256:2c8b5bd9fc09bfde001dd6a6f7cd19294a20be098d555b64c945a1de8a233a49"
container="$(docker run -d --network none -e POSTGRES_PASSWORD=temporary-test-only "$image")"
ready=false
for i in $(seq 1 60); do
  if docker exec "$container" pg_isready -h 127.0.0.1 -U postgres >/dev/null 2>&1; then ready=true; break; fi
  sleep 1
done
test "$ready" = true
docker exec "$container" psql -v ON_ERROR_STOP=1 -U postgres -c \
  "CREATE TABLE public.drill (id integer PRIMARY KEY, label text NOT NULL); INSERT INTO public.drill VALUES (1, 'synthetic');" >/dev/null
mkdir -m 700 "$tmp/credentials"
printf '[timeless]\nhost=127.0.0.1\nport=5432\ndbname=postgres\nuser=postgres\nsslmode=disable\n' \
  > "$tmp/credentials/pg_service.conf"
printf '127.0.0.1:5432:postgres:postgres:temporary-test-only\n' > "$tmp/credentials/pgpass"
chmod 600 "$tmp/credentials/"*
# Match the production read-only credential mount using an isolated database.
docker run --rm --network "container:$container" \
  --mount "type=bind,src=$tmp/credentials,dst=/run/timeless,readonly" \
  -e PGSERVICEFILE=/run/timeless/pg_service.conf -e PGPASSFILE=/run/timeless/pgpass \
  "$image" pg_dump --dbname=service=timeless -Fc --no-owner > "$tmp/database.dump"
age-keygen -o "$tmp/key" 2>/dev/null
recipient="$(age-keygen -y "$tmp/key")"
age -r "$recipient" -o "$tmp/backup.age" "$tmp/database.dump"
age -d -i "$tmp/key" -o "$tmp/restored.dump" "$tmp/backup.age"
cmp "$tmp/database.dump" "$tmp/restored.dump"
docker exec "$container" createdb -U postgres restored
docker exec -i "$container" pg_restore -U postgres --no-owner --exit-on-error -d restored < "$tmp/restored.dump"
result="$(docker exec "$container" psql -U postgres -d restored -Atc 'SELECT label FROM public.drill WHERE id=1')"
test "$result" = synthetic
echo "Synthetic encrypted database restore passed."
