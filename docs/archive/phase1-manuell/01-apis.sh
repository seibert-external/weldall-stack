#!/usr/bin/env bash
# Step 1: enable the Google Cloud APIs (guide step 1). Repeatable.
set -euo pipefail
cd "$(dirname "$0")"
. ./env.sh

step "Enable APIs in ${PROJECT}"
# sqladmin is also what the Cloud SQL Auth Proxy calls at runtime.
gcloud services enable run.googleapis.com sqladmin.googleapis.com \
  secretmanager.googleapis.com iam.googleapis.com

gcloud services list --enabled \
  --filter="config.name:(run.googleapis.com sqladmin.googleapis.com secretmanager.googleapis.com iam.googleapis.com)" \
  --format="value(config.name)"
