#!/usr/bin/env bash
# Dumps the databases of Weldall and, if present, the model app and artifacts to backups/ and
# deletes dumps older than 14 days.
set -euo pipefail
cd "$(dirname "$0")"
umask 077
mkdir -p backups
stamp=$(date -u +%Y%m%dT%H%M%SZ)
databases=$(docker compose exec -T postgres psql -U weldall -d postgres -Atc \
  "SELECT datname FROM pg_database WHERE datname IN ('weldall', 'model_app', 'artifacts')")
trap 'rm -f backups/*.part' EXIT
for database in $databases; do
  file="backups/$database-$stamp.dump"
  docker compose exec -T postgres pg_dump -U weldall -d "$database" --format=custom < /dev/null > "$file.part"
  mv "$file.part" "$file"
  echo "$file"
done
find backups \( -name 'weldall-*.dump' -o -name 'model_app-*.dump' -o -name 'artifacts-*.dump' \) -mtime +14 -delete
