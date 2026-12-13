#!/usr/bin/env bash
# Step 5: one-time grant so that weldall-run may run the Prisma migrations.
#
# Without any database password: the person running this script logs in with
# their own Google identity through the Cloud SQL Data API (execute-sql).
#   1. allow the Data API on the instance (off by default),
#   2. add the caller as a temporary IAM database user with cloudsqlsuperuser,
#   3. run the GRANT statements as that user,
#   4. remove the temporary user and disallow the Data API again (trap, also on failure).
#
# Needs the gcloud beta component (Cloud Shell has it). Repeatable: GRANT is idempotent.
set -euo pipefail
cd "$(dirname "$0")"
. ./env.sh

account=$(gcloud config get-value account 2>/dev/null)
if [ -z "$account" ]; then
  echo "No active gcloud account. Run: gcloud auth login" >&2
  exit 1
fi
case "$account" in
  *.gserviceaccount.com)
    admin_type=cloud_iam_service_account
    admin_db_user="${account%.gserviceaccount.com}"
    ;;
  *)
    admin_type=cloud_iam_user
    admin_db_user="$account"
    ;;
esac

users=$(gcloud sql users list --instance "$INSTANCE" --format="value(name)")
if printf '%s\n' "$users" | grep -qxF "$admin_db_user"; then
  echo "Database user ${admin_db_user} already exists on ${INSTANCE}." >&2
  echo "This script only removes a temporary user it created itself. Remove or reuse it by hand:" >&2
  echo "  gcloud sql users delete ${admin_db_user} --instance ${INSTANCE}" >&2
  exit 1
fi
if ! printf '%s\n' "$users" | grep -qxF "$RUN_DB_USER"; then
  echo "Database user ${RUN_DB_USER} is missing. Run 04-iam-db-user.sh first." >&2
  exit 1
fi

created_admin=no
cleanup() {
  rc=$?
  if [ "$created_admin" = yes ]; then
    step "Remove temporary database user ${admin_db_user}"
    gcloud sql users delete "$admin_db_user" --instance "$INSTANCE" --quiet \
      || echo "WARNING: could not remove ${admin_db_user}; remove it by hand." >&2
  fi
  step "Disallow the Data API again"
  gcloud beta sql instances patch "$INSTANCE" --data-api-access=DISALLOW_DATA_API --quiet \
    || echo "WARNING: Data API still allowed on ${INSTANCE}; disallow it by hand." >&2
  exit "$rc"
}
trap cleanup EXIT

step "Allow the Data API on ${INSTANCE} (temporarily)"
gcloud beta sql instances patch "$INSTANCE" --data-api-access=ALLOW_DATA_API --quiet

step "Add ${admin_db_user} as temporary IAM database user with cloudsqlsuperuser"
gcloud sql users create "$admin_db_user" \
  --instance "$INSTANCE" \
  --type "$admin_type" \
  --database-roles cloudsqlsuperuser
created_admin=yes

run_sql() {
  # The Data API logs in as the caller's IAM database user (no --user, no password).
  attempt=1
  while ! gcloud beta sql instances execute-sql "$INSTANCE" --database "$DATABASE" --sql "$1"; do
    if [ "$attempt" -ge 6 ]; then
      return 1
    fi
    echo "execute-sql failed (attempt ${attempt}/6), retrying in 20 s (IAM propagation) ..." >&2
    attempt=$((attempt + 1))
    sleep 20
  done
}

step "Grant ${RUN_DB_USER} what prisma migrate deploy needs"
# CREATE ON DATABASE: required by "CREATE SCHEMA IF NOT EXISTS public" in the
# baseline migration. PostgreSQL checks it before it looks whether the schema exists.
# ALL ON SCHEMA public (= USAGE, CREATE): create tables, types and indexes,
# including _prisma_migrations. The objects then belong to weldall-run.
run_sql "GRANT CREATE ON DATABASE \"${DATABASE}\" TO \"${RUN_DB_USER}\"; GRANT ALL ON SCHEMA public TO \"${RUN_DB_USER}\";"

step "Check the grant (read-only query; a failure here does not undo the grant)"
run_sql "SELECT has_database_privilege('${RUN_DB_USER}', '${DATABASE}', 'CREATE') AS db_create, has_schema_privilege('${RUN_DB_USER}', 'public', 'CREATE') AS schema_create, pg_get_userbyid((SELECT datdba FROM pg_database WHERE datname = '${DATABASE}')) AS db_owner, (SELECT nspowner::regrole::text FROM pg_namespace WHERE nspname = 'public') AS public_owner;" \
  || echo "Check query failed; record the output for protocol.md." >&2
