#!/usr/bin/env bash
# Step 8: checks from guide step 7, plus the proxy log and the start order.
# Read-only. Prints no secret.
set -euo pipefail
cd "$(dirname "$0")"
. ./env.sh

PROJECT_NUMBER=$(project_number)
WELDALL_URL="https://${SERVICE}-${PROJECT_NUMBER}.${REGION}.run.app"
failed=0

step "Issuer (expected: ${WELDALL_URL})"
issuer=$(curl -s "${WELDALL_URL}/.well-known/openid-configuration" | jq -r .issuer)
echo "$issuer"
[ "$issuer" = "$WELDALL_URL" ] || { echo "FAIL: issuer differs" >&2; failed=1; }

step "API without login (expected: invalid_token)"
answer=$(curl -s "${WELDALL_URL}/api/me/skills")
echo "$answer"
case "$answer" in *invalid_token*) ;; *) echo "FAIL: no invalid_token" >&2; failed=1 ;; esac

revision=$(gcloud run services describe "$SERVICE" --region "$REGION" \
  --format="value(status.latestReadyRevisionName)")
echo "latest ready revision: ${revision}"

step "Log of revision ${revision}: proxy start, migrations, server start (in time order)"
log=$(gcloud logging read \
  "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${SERVICE}\" AND resource.labels.revision_name=\"${revision}\"" \
  --order=asc --limit 500 --freshness=1d \
  --format="value(timestamp,textPayload,jsonPayload.message)")
printf '%s\n' "$log" | grep -E "ready for new connections|Listening on|migrations found|Applying migration|successfully applied|No pending|Deployment initialization|server initialized|rror|denied|FATAL|password" || true

case "$log" in
  *"server initialized"*) ;;
  *) echo "FAIL: no 'Weldall server initialized' in the log" >&2; failed=1 ;;
esac

step "Database authentication errors (expected: none)"
gcloud logging read \
  "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${SERVICE}\" AND resource.labels.revision_name=\"${revision}\" AND severity>=ERROR" \
  --order=asc --limit 50 --freshness=1d \
  --format="value(timestamp,textPayload,jsonPayload.message)"

step "No password in the service configuration (expected: POSTGRES_URL without ':<password>@')"
gcloud run services describe "$SERVICE" --region "$REGION" --format=json \
  | jq -r '.spec.template.spec.containers[] | select(.name == "weldall") | .env[] | select(.name == "POSTGRES_URL") | .value'

if [ "$failed" -ne 0 ]; then
  echo "Verification FAILED" >&2
  exit 1
fi
echo "Verification passed"
