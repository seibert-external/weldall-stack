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
if [ "$database" = model_app ]; then
  # On a rebuilt server the user is missing; its password is in model-app.env.
  password=$(sed -n 's|^MODEL_APP_DATABASE_URL=postgresql://model_app:\([0-9a-f]*\)@.*|\1|p' model-app.env)
  [ -n "$password" ] || { echo "no database password in model-app.env" >&2; exit 1; }
  postgres psql -U weldall -d postgres -v ON_ERROR_STOP=1 -q <<SQL
SELECT 'CREATE ROLE model_app LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'model_app') \\gexec
ALTER ROLE model_app PASSWORD '$password';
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
