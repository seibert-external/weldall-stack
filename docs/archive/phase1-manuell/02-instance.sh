#!/usr/bin/env bash
# Step 2: Cloud SQL instance with IAM database authentication, plus the database
# (guide step 2, plus cloudsql.iam_authentication=on). Takes about 15 minutes.
# Repeatable: an existing instance is checked instead of recreated.
set -euo pipefail
cd "$(dirname "$0")"
. ./env.sh

if gcloud sql instances describe "$INSTANCE" --format="value(name)" >/dev/null 2>&1; then
  step "Instance ${INSTANCE} exists, checking it"
  iam_flag=$(gcloud sql instances describe "$INSTANCE" --format=json \
    | jq -r '.settings.databaseFlags[]? | select(.name == "cloudsql.iam_authentication") | .value')
  echo "cloudsql.iam_authentication: ${iam_flag:-<not set>}"
  if [ "$iam_flag" != "on" ]; then
    echo "Instance ${INSTANCE} exists without cloudsql.iam_authentication=on." >&2
    echo "Set it deliberately (patch replaces ALL database flags):" >&2
    echo "  gcloud sql instances patch ${INSTANCE} --database-flags cloudsql.iam_authentication=on" >&2
    exit 1
  fi
else
  step "Create instance ${INSTANCE} (about 15 minutes)"
  # No --root-password: we never set a password for the built-in user postgres.
  # --assign-ip: the Auth Proxy connects to the public IP by default (port 3307,
  # TLS 1.3, no authorized networks needed).
  gcloud sql instances create "$INSTANCE" \
    --region "$REGION" \
    --database-version POSTGRES_16 \
    --edition ENTERPRISE \
    --tier "$DB_TIER" \
    --assign-ip \
    --database-flags cloudsql.iam_authentication=on
fi

if gcloud sql databases describe "$DATABASE" --instance "$INSTANCE" >/dev/null 2>&1; then
  step "Database ${DATABASE} exists"
else
  step "Create database ${DATABASE}"
  gcloud sql databases create "$DATABASE" --instance "$INSTANCE"
fi

gcloud sql instances describe "$INSTANCE" \
  --format="table(name,state,databaseVersion,connectionName,ipAddresses[].type.list(),settings.databaseFlags[].name.list())"
