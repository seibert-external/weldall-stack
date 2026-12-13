#!/usr/bin/env bash
# Step 7: render service.yaml from the template, deploy it with
# "gcloud run services replace", and make the service publicly reachable.
# Repeatable: replace creates a new revision only if the configuration changed.
set -euo pipefail
cd "$(dirname "$0")"
. ./env.sh

if ! command -v envsubst >/dev/null 2>&1; then
  echo "envsubst is missing (package gettext; macOS: brew install gettext)." >&2
  exit 1
fi

PROJECT_NUMBER=$(project_number)
export PROJECT_NUMBER

step "Render service.yaml (contains no secret values, only secret names)"
# Only these four variables are substituted; any other "$" stays as it is.
# shellcheck disable=SC2016  # literal ${...}: envsubst's variable list
envsubst '${PROJECT} ${PROJECT_NUMBER} ${REGION} ${WELDALL_VERSION}' \
  < service.yaml.tmpl > service.yaml
# shellcheck disable=SC2016
if grep -n '\${' service.yaml; then
  echo "Unsubstituted placeholder in service.yaml (see above)." >&2
  exit 1
fi

step "Deploy ${SERVICE} (waits until the revision is ready or failed)"
gcloud run services replace service.yaml --region "$REGION"

step "Allow unauthenticated access (browsers, CLI, resource servers)"
gcloud run services add-iam-policy-binding "$SERVICE" --region "$REGION" \
  --member allUsers --role roles/run.invoker --format=none

gcloud run services describe "$SERVICE" --region "$REGION" \
  --format="table(status.url,status.latestReadyRevisionName,status.conditions[0].status)"
echo "Expected URL: https://${SERVICE}-${PROJECT_NUMBER}.${REGION}.run.app"
