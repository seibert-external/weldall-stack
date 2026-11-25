#!/usr/bin/env bash
# Runs the steps around Terraform with the values from terraform.tfvars, so that file
# stays the only place where project, region, instance and domain are entered.
#
#   ./run.sh bootstrap   create the bucket for the Terraform state (once)
#   ./run.sh init        terraform init against that bucket
#   ./run.sh secrets     generate the Weldall secrets (after stage 1)
#   ./run.sh grant       one-time database grant (after stage 1, before stage 2)
#   ./run.sh verify      check the running deployment (extra flags are passed on,
#                        for example --grant-audit or --proxy-url URL)
#
# terraform plan and apply are run directly in this directory.
# The state bucket is named PROJECT-tfstate; set TF_STATE_BUCKET to use another name.
# DRY_RUN=1 prints the commands instead of running them.
set -euo pipefail
cd "$(dirname "$0")"

tfvars=terraform.tfvars
scripts=../terraform/google-cloud/scripts

if [ ! -f "$tfvars" ]; then
  echo "Missing $tfvars. Copy terraform.tfvars.example and fill it in." >&2
  exit 1
fi

# Reads a quoted string value: key = "value"   (comments after the value are ignored)
value() {
  sed -nE "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\"([^\"]*)\".*/\1/p" "$tfvars" | head -n 1
}

project=$(value project)
region=$(value region)
instance=$(value instance_name)
domain=$(value domain)

if [ -z "$project" ] || [ "$project" = "your-project-id" ]; then
  echo "Set project in $tfvars first." >&2
  exit 1
fi
if [ "$domain" = "weldall.example.com" ]; then
  echo "Set domain in $tfvars to your own host name, or remove the line." >&2
  exit 1
fi

bucket=${TF_STATE_BUCKET:-${project}-tfstate}

run() {
  if [ "${DRY_RUN:-}" = 1 ]; then
    printf '+'
    printf ' %q' "$@"
    printf '\n'
  else
    "$@"
  fi
}

command=${1:-}
[ $# -gt 0 ] && shift

case "$command" in
  bootstrap)
    run gcloud storage buckets create "gs://${bucket}" --project "$project" \
      --location "$region" --uniform-bucket-level-access --public-access-prevention
    run gcloud storage buckets update "gs://${bucket}" --project "$project" --versioning
    ;;
  init)
    run terraform init -backend-config="bucket=${bucket}" -backend-config="prefix=weldall" "$@"
    ;;
  secrets)
    run "$scripts/generate-secrets.sh" --project "$project" "$@"
    ;;
  grant)
    run "$scripts/grant-database.sh" --project "$project" --instance "$instance" "$@"
    ;;
  verify)
    issuer=()
    [ -n "$domain" ] && issuer=(--issuer "https://${domain}")
    run "$scripts/verify.sh" --project "$project" --region "$region" --instance "$instance" \
      ${issuer[@]+"${issuer[@]}"} "$@"
    ;;
  *)
    sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
    exit 2
    ;;
esac
