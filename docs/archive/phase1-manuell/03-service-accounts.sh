#!/usr/bin/env bash
# Step 3: service accounts and project roles (guide step 4, plus
# roles/cloudsql.instanceUser for the IAM database login). Repeatable.
set -euo pipefail
cd "$(dirname "$0")"
. ./env.sh

ensure_sa() {
  if gcloud iam service-accounts describe "${1}@${PROJECT}.iam.gserviceaccount.com" >/dev/null 2>&1; then
    echo "service account ${1} exists"
  else
    gcloud iam service-accounts create "$1" --display-name "$2"
  fi
}

step "Service accounts"
ensure_sa "$RUN_SA_NAME" "Weldall on Cloud Run"
# Only for the discovery proxy (later phases); it gets no role.
ensure_sa "$PROXY_SA_NAME" "Weldall discovery proxy on Cloud Run"

step "Roles for ${RUN_SA}"
# cloudsql.client: cloudsql.instances.connect (Auth Proxy).
# cloudsql.instanceUser: cloudsql.instances.login (IAM database login).
for role in roles/cloudsql.client roles/cloudsql.instanceUser; do
  gcloud projects add-iam-policy-binding "$PROJECT" \
    --member "serviceAccount:${RUN_SA}" \
    --role "$role" --condition=None --format=none
  echo "granted ${role}"
done

gcloud projects get-iam-policy "$PROJECT" \
  --flatten="bindings[].members" \
  --filter="bindings.members:serviceAccount:${RUN_SA}" \
  --format="value(bindings.role)"
