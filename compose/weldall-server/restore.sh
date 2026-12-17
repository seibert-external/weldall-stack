#!/usr/bin/env bash
# Replaces Weldall's database with a dump from backup.sh. Everything written since is lost.
# The dump is restored next to the live database first, so a broken dump changes nothing.
#
#   ./restore.sh backups/FILE.dump
set -euo pipefail
cd "$(dirname "$0")"
dump=${1:?usage: ./restore.sh backups/FILE.dump}
[ -s "$dump" ] || { echo "no such dump: $dump" >&2; exit 1; }
postgres() { docker compose exec -T postgres "$@"; }
postgres dropdb -U weldall --if-exists weldall_new
postgres createdb -U weldall weldall_new
postgres pg_restore -U weldall -d weldall_new --exit-on-error < "$dump"
docker compose stop weldall
postgres dropdb -U weldall --force weldall
postgres psql -U weldall -d postgres -qc 'ALTER DATABASE weldall_new RENAME TO weldall'
docker compose up -d --wait
