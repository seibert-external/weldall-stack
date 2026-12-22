#!/usr/bin/env bash
# Runs the steps around Terraform with the values from terraform.tfvars, so that file
# stays the only place where project, region, instance and domain are entered.
#
#   ./run.sh bootstrap   create the bucket for the Terraform state (once)
#   ./run.sh init        terraform init against that bucket
#   ./run.sh prepare     after stage 1: generate the keys of Weldall and its parts in Secret
#                        Manager and run the one-time database grants (before stage 2)
#   ./run.sh verify      check the running Weldall (extra flags are passed on,
#                        for example --grant-audit or --proxy-url URL)
#   ./run.sh config DIR  after stage 2: write the parts' Weldall configuration into DIR
#
# terraform plan and apply are run directly in this directory.
# The state bucket is named PROJECT-tfstate; set TF_STATE_BUCKET to use another name.
# DRY_RUN=1 prints the commands instead of running them.
set -euo pipefail
cd "$(dirname "$0")"

tfvars=terraform.tfvars
scripts=../weldall-server/scripts
stack_scripts=../weldall-stack/scripts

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
instance=${instance:-weldall-db}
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
  prepare)
    stack=$(terraform output -json stack)
    plan=$(jq '.artifacts.grant as $artifacts | .prepare | .grants += [$artifacts // empty]' <<< "$stack")
    run "$scripts/generate-secrets.sh" --project "$project"
    if [ "$(jq .registry <<< "$plan")" = true ]; then
      github=()
      [ "$(jq .registry_github <<< "$plan")" = true ] && github=(--key registry-git-credential-key)
      run "$stack_scripts/part-keys.sh" "$project" \
        --pair registry-signing-private-jwk registry-signing-public-jwk \
        --pair registry-machine-private-jwk registry-machine-public-jwk ${github[@]+"${github[@]}"}
    fi
    if [ "$(jq .model_app <<< "$plan")" = true ]; then
      run "$stack_scripts/part-keys.sh" "$project" \
        --pair model-app-signing-jwk model-app-signing-public-jwk \
        --pair model-app-machine-jwk model-app-machine-public-jwk \
        --key model-app-credential-key
    fi
    if jq -e .artifacts <<< "$stack" > /dev/null; then
      run "$stack_scripts/part-keys.sh" "$project" \
        --pair artifacts-signing-private-jwk artifacts-signing-public-jwk \
        --pair artifacts-machine-private-jwk artifacts-machine-public-jwk \
        --key artifacts-view-token-secret --key artifacts-log-subject-key \
        --key artifacts-encryption-key
    fi
    jq -r '.grants[] | [.instance, .database, .db_user] | @tsv' <<< "$plan" |
      while IFS=$'\t' read -r grant_instance database db_user; do
        run "$scripts/grant-database.sh" --project "$project" --instance "$grant_instance" \
          --database "$database" --db-user "$db_user" < /dev/null
      done
    ;;
  verify)
    issuer=()
    [ -n "$domain" ] && issuer=(--issuer "https://${domain}")
    db_users=()
    while read -r user; do
      [ -n "$user" ] && db_users+=(--db-user "$user")
    done < <(terraform output -json stack | jq -r '.prepare.shared_db_users[], (.artifacts.shared_db_users // [])[]')
    run "$scripts/verify.sh" --project "$project" --region "$region" --instance "$instance" \
      ${issuer[@]+"${issuer[@]}"} ${db_users[@]+"${db_users[@]}"} "$@"
    ;;
  config)
    dir=${1:?Usage: ./run.sh config DIR}
    mkdir -p "$dir"
    config=$(terraform output -json stack | jq '.weldall_config + (.artifacts.weldall_config // {})')
    jq -r 'keys[]' <<< "$config" | while read -r name; do
      jq -r --arg name "$name" '.[$name]' <<< "$config" > "$dir/$name"
      echo "wrote $dir/$name"
    done
    ;;
  *)
    sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
    exit 2
    ;;
esac
