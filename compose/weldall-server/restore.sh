#!/usr/bin/env bash
# Replaces one database with a dump from backup.sh; the file name says which: weldall-... or
# model_app-... Everything written since is lost. The dump is restored next to the live
# database first, so a broken dump changes nothing.
#
#   ./restore.sh backups/FILE.dump
set -euo pipefail
cd "$(dirname "$0")"
dump=${1:?usage: ./restore.sh backups/FILE.dump}
[ -s "$dump" ] || { echo "no such dump: $dump" >&2; exit 1; }
case "${dump##*/}" in
  weldall-*) database=weldall service=weldall ;;
  model_app-*) database=model_app service=model-app ;;
  *) echo "the file name must start with weldall- or model_app-" >&2; exit 1 ;;
esac
postgres() { docker compose exec -T postgres "$@"; }
postgres dropdb -U weldall --if-exists "${database}_new"
# Each database belongs to the user of the same name.
postgres createdb -U weldall --owner "$database" "${database}_new"
postgres pg_restore -U weldall -d "${database}_new" --exit-on-error < "$dump"
docker compose stop "$service"
postgres dropdb -U weldall --force "$database"
postgres psql -U weldall -d postgres -qc "ALTER DATABASE ${database}_new RENAME TO $database"
docker compose up -d --wait
