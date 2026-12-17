#!/usr/bin/env bash
# Dumps Weldall's database to backups/ and deletes dumps older than 14 days.
set -euo pipefail
cd "$(dirname "$0")"
umask 077
mkdir -p backups
file="backups/weldall-$(date -u +%Y%m%dT%H%M%SZ).dump"
trap 'rm -f "$file.part"' EXIT
docker compose exec -T postgres pg_dump -U weldall -d weldall --format=custom > "$file.part"
mv "$file.part" "$file"
find backups -name 'weldall-*.dump' -mtime +14 -delete
echo "$file"
