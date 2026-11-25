#!/usr/bin/env bash
# Step 4: database user for weldall-run with IAM authentication. No password.
# Repeatable.
set -euo pipefail
cd "$(dirname "$0")"
. ./env.sh

users=$(gcloud sql users list --instance "$INSTANCE" --format="value(name)")
if printf '%s\n' "$users" | grep -qxF "$RUN_DB_USER"; then
  step "Database user ${RUN_DB_USER} exists"
else
  step "Create IAM database user ${RUN_DB_USER}"
  # The username is the service account e-mail without ".gserviceaccount.com".
  # No --database-roles: the user gets exactly the privileges of step 5.
  gcloud sql users create "$RUN_DB_USER" \
    --instance "$INSTANCE" \
    --type cloud_iam_service_account
fi

gcloud sql users list --instance "$INSTANCE" --format="table(name,type)"
