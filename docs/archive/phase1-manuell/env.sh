# shellcheck shell=bash disable=SC2034  # variables are used by the sourcing scripts
# Shared settings for the Phase 1 scripts. Sourced by every numbered script,
# not executed on its own. Replace the placeholder values before the first run.
#
# Works in bash and zsh. Write "${PROJECT}:${REGION}" with braces everywhere:
# zsh reads "$PROJECT:" as a history modifier otherwise.

# Google Cloud project of the reference environment (e.g. weldall-reference).
PROJECT=your-project-id

# Region of Cloud Run and Cloud SQL. Both must be the same region.
REGION=europe-west3

# Weldall image tag on Docker Hub, a full X.Y.Z tag (no moving tag such as 0.5 or latest).
WELDALL_VERSION=0.0.0

# Database machine type. db-f1-micro is shared-core and only for tests.
DB_TIER=db-f1-micro

# Fixed names (same as in apps/docs/src/content/docs/google-cloud.mdx).
INSTANCE=weldall-db
DATABASE=weldall
SERVICE=weldall
RUN_SA_NAME=weldall-run
PROXY_SA_NAME=weldall-proxy-run

# Derived values. Do not edit.
RUN_SA="${RUN_SA_NAME}@${PROJECT}.iam.gserviceaccount.com"
# Database user name of a service account: e-mail without ".gserviceaccount.com".
RUN_DB_USER="${RUN_SA_NAME}@${PROJECT}.iam"

export PROJECT REGION WELDALL_VERSION

if [ "$PROJECT" = "your-project-id" ] || [ "$WELDALL_VERSION" = "0.0.0" ]; then
  echo "env.sh: set PROJECT and WELDALL_VERSION first." >&2
  exit 1
fi

# Every gcloud call goes to this project, independent of the active gcloud configuration.
CLOUDSDK_CORE_PROJECT="$PROJECT"
export CLOUDSDK_CORE_PROJECT

project_number() {
  gcloud projects describe "$PROJECT" --format="value(projectNumber)"
}

step() {
  printf '\n==> %s\n' "$*"
}
