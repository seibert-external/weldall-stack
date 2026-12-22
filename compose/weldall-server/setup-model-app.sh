#!/usr/bin/env bash
# Prepares the model app next to a running Weldall: its database, its keys in model-app.env,
# model-providers.json, and the Weldall configuration in weldall-config/model-app.yml.
# Prints no secret. Runs once; it never overwrites model-app.env.
#
#   ./setup-model-app.sh models.example.com
set -euo pipefail
cd "$(dirname "$0")"

domain=${1:-}
[[ "$domain" =~ ^[a-z0-9-]+(\.[a-z0-9-]+)+$ ]] || { echo "usage: $0 HOSTNAME (lowercase, without https://)" >&2; exit 1; }
[ -e .env ] || { echo "run setup.sh first" >&2; exit 1; }
[ ! -e model-app.env ] || { echo "model-app.env exists" >&2; exit 1; }

manifest=$(ls ../../manifest/*.yaml | sort -V | tail -n 1)
field() { awk -v key="$1:" '$1 == "model-app:" { found = 1 } found && $1 == key { print $2; exit }' "$manifest"; }
image="$(field image):$(field version)@$(field digest)"

umask 077
tmp=$(mktemp -d .model-app.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
password=$(openssl rand -hex 32)
docker run --rm -i -e DOMAIN="$domain" node:24-slim node - > "$tmp/out" < model-app-keys.js

# A database user of its own, without rights on Weldall's tables. The password goes in through stdin.
docker compose exec -T postgres psql -U weldall -d postgres -v ON_ERROR_STOP=1 -q <<SQL
SELECT 'CREATE ROLE model_app LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'model_app') \\gexec
ALTER ROLE model_app PASSWORD '$password';
SELECT 'CREATE DATABASE model_app OWNER model_app' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'model_app') \\gexec
SQL

[ -e model-providers.json ] || cp model-providers.example.json model-providers.json
chmod 644 model-providers.json # read by the container's unprivileged user; holds no secret
mkdir -p weldall-config
sed '1,/^---$/d' "$tmp/out" > weldall-config/model-app.yml
{
  sed '/^---$/,$d' "$tmp/out"
  echo "MODEL_APP_DATABASE_URL=postgresql://model_app:$password@postgres:5432/model_app"
} > "$tmp/env"
# Keeps artifacts, if it is switched on.
files=$(sed -n 's/^COMPOSE_FILE=//p' .env | tail -n 1)
{
  sed '/^COMPOSE_FILE=/d' .env
  echo "COMPOSE_FILE=${files:-compose.yaml}:compose.model-app.yaml"
  echo "MODEL_APP_DOMAIN=$domain"
  echo "MODEL_APP_IMAGE=$image"
} > "$tmp/dotenv"
mv "$tmp/env" model-app.env
mv "$tmp/dotenv" .env
echo "Prepared https://$domain with $image"
