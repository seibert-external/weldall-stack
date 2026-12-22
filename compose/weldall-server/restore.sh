#!/usr/bin/env bash
# Replaces one database with a dump from backup.sh; the file name says which: weldall-...,
# model_app-... or artifacts-... Everything written since is lost. The dump is restored next
# to the live database first, so a broken dump changes nothing.
#
#   ./restore.sh backups/FILE.dump
set -euo pipefail
cd "$(dirname "$0")"
dump=${1:?usage: ./restore.sh backups/FILE.dump}
[ -s "$dump" ] || { echo "no such dump: $dump" >&2; exit 1; }
case "${dump##*/}" in
  weldall-*) database=weldall service=weldall ;;
  model_app-*) database=model_app service=model-app variable=MODEL_APP_DATABASE_URL ;;
  artifacts-*) database=artifacts service=artifacts variable=ARTIFACTS_DATABASE_URL ;;
  *) echo "the file name must start with weldall-, model_app- or artifacts-" >&2; exit 1 ;;
esac
postgres() { docker compose exec -T postgres "$@"; }
if [ "$database" != weldall ]; then
  # On a rebuilt server the user is missing; its password is in SERVICE.env.
  password=$(sed -n "s|^$variable=postgresql://$database:\([0-9a-f]*\)@.*|\1|p" "$service.env")
  [ -n "$password" ] || { echo "no database password in $service.env" >&2; exit 1; }
  postgres psql -U weldall -d postgres -v ON_ERROR_STOP=1 -q <<SQL
SELECT 'CREATE ROLE $database LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '$database') \\gexec
ALTER ROLE $database PASSWORD '$password';
SQL
fi
postgres dropdb -U weldall --if-exists "${database}_new"
# Each database belongs to the user of the same name.
postgres createdb -U weldall --owner "$database" "${database}_new"
postgres pg_restore -U weldall -d "${database}_new" --exit-on-error < "$dump"
docker compose stop "$service"
postgres dropdb -U weldall --if-exists --force "$database"
postgres psql -U weldall -d postgres -qc "ALTER DATABASE ${database}_new RENAME TO $database"
docker compose up -d --wait
