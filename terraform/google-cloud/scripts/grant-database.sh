#!/usr/bin/env bash
# One-time database grant so that the IAM database user of weldall-run may run the
# Prisma migrations. Run it after stage 1 and BEFORE the first start of Weldall:
# a start without the grant leaves a failed migration behind (see README).
#
# No database password is involved at any point. The caller logs in with their own
# Google identity through the Cloud SQL Data API (execute-sql):
#   1. allow the Data API on the instance (Terraform keeps it disallowed),
#   2. add the caller as a temporary IAM database user with cloudsqlsuperuser,
#   3. run the two GRANT statements as that user and check the result,
#   4. remove the temporary user and disallow the Data API again (also on failure).
#
# With sql_data_access_logs = true, steps 2 to 4 appear in the Data Access audit log
# under the caller's identity.
#
# Usage: grant-database.sh --project PROJECT_ID --instance INSTANCE
#                          [--database weldall] [--db-user weldall-run@PROJECT_ID.iam]
# Needs: gcloud with the beta component, jq. The caller needs roles/cloudsql.admin
# (included in Owner). Repeatable: GRANT is idempotent.
set -euo pipefail

usage() {
  echo "Usage: $0 --project PROJECT_ID --instance INSTANCE [--database NAME] [--db-user NAME]" >&2
  exit 2
}

project="" instance="" database="weldall" db_user=""
while [ $# -gt 0 ]; do
  case "$1" in
    --project) project="${2:-}"; shift 2 ;;
    --instance) instance="${2:-}"; shift 2 ;;
    --database) database="${2:-}"; shift 2 ;;
    --db-user) db_user="${2:-}"; shift 2 ;;
    *) usage ;;
  esac
done
[ -n "$project" ] && [ -n "$instance" ] || usage
[ -n "$db_user" ] || db_user="weldall-run@${project}.iam"

step() { printf '\n==> %s\n' "$*"; }
sql() { gcloud sql --project "$project" "$@"; }
beta_sql() { gcloud beta sql --project "$project" "$@"; }

account=$(gcloud config get-value account 2>/dev/null)
[ -n "$account" ] || { echo "No active gcloud account. Run: gcloud auth login" >&2; exit 1; }
case "$account" in
  *.gserviceaccount.com) admin_type=cloud_iam_service_account; admin_db_user="${account%.gserviceaccount.com}" ;;
  *) admin_type=cloud_iam_user; admin_db_user="$account" ;;
esac

users=$(sql users list --instance "$instance" --format="value(name)")
if printf '%s\n' "$users" | grep -qxF "$admin_db_user"; then
  echo "Database user ${admin_db_user} already exists on ${instance}." >&2
  echo "This script only removes a temporary user it created itself. Remove it by hand:" >&2
  echo "  gcloud sql users delete ${admin_db_user} --instance ${instance} --project ${project}" >&2
  exit 1
fi
if ! printf '%s\n' "$users" | grep -qxF "$db_user"; then
  echo "Database user ${db_user} is missing. Run stage 1 (terraform apply) first." >&2
  exit 1
fi

created_admin=no
cleanup() {
  rc=$?
  if [ "$created_admin" = yes ]; then
    step "Remove temporary database user ${admin_db_user}"
    sql users delete "$admin_db_user" --instance "$instance" --quiet \
      || { echo "WARNING: could not remove ${admin_db_user}; remove it by hand." >&2; rc=1; }
  fi
  step "Disallow the Data API again"
  beta_sql instances patch "$instance" --data-api-access=DISALLOW_DATA_API --quiet \
    || { echo "WARNING: Data API still allowed on ${instance}; disallow it by hand." >&2; rc=1; }
  exit "$rc"
}
trap cleanup EXIT

step "Allow the Data API on ${instance} (temporarily)"
beta_sql instances patch "$instance" --data-api-access=ALLOW_DATA_API --quiet

step "Add ${admin_db_user} as temporary IAM database user with cloudsqlsuperuser"
sql users create "$admin_db_user" --instance "$instance" --type "$admin_type" \
  --database-roles cloudsqlsuperuser
created_admin=yes

run_sql() {
  # The Data API logs in as the caller's IAM database user (no --user, no password).
  # Retries cover the propagation of the new database user.
  attempt=1
  while ! beta_sql instances execute-sql "$instance" --database "$database" --sql "$1" --format=json; do
    [ "$attempt" -lt 6 ] || return 1
    echo "execute-sql failed (attempt ${attempt}/6), retrying in 20 s ..." >&2
    attempt=$((attempt + 1))
    sleep 20
  done
}

step "Grant ${db_user} what prisma migrate deploy needs"
# CREATE ON DATABASE: "CREATE SCHEMA IF NOT EXISTS public" in the baseline migration
# needs it; PostgreSQL checks it before it looks whether the schema exists.
# ALL ON SCHEMA public (USAGE, CREATE): tables, types, indexes and _prisma_migrations,
# which then belong to the Weldall database user.
run_sql "GRANT CREATE ON DATABASE \"${database}\" TO \"${db_user}\"; GRANT ALL ON SCHEMA public TO \"${db_user}\";" >/dev/null

step "Check the grant"
check=$(run_sql "SELECT has_database_privilege('${db_user}', '${database}', 'CREATE')::text AS db_create, has_schema_privilege('${db_user}', 'public', 'CREATE')::text AS schema_create, pg_get_userbyid((SELECT datdba FROM pg_database WHERE datname = '${database}')) AS db_owner, (SELECT nspowner::regrole::text FROM pg_namespace WHERE nspname = 'public') AS public_owner;")
values=$(printf '%s' "$check" | jq -r '[.. | objects | select(has("value")) | .value | tostring] | join(" ")')
echo "db_create schema_create db_owner public_owner: ${values}"
case "$values" in
  "true true "*) echo "Grant OK" ;;
  *) echo "Grant check failed; output was:" >&2; printf '%s\n' "$check" >&2; exit 1 ;;
esac
