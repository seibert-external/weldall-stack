#!/usr/bin/env bash
# Prepares artifacts next to a running Weldall: its database, its keys and login app in
# artifacts.env, and the Weldall configuration in weldall-config/artifacts.yml.
# Prints no secret. Runs once; it never overwrites artifacts.env.
#
#   ./setup-artifacts.sh artifacts.example.com artifacts-render.example.com \
#     https://login.microsoftonline.com/<tenant-id>/v2.0 <client-id> example.com
set -euo pipefail
cd "$(dirname "$0")"

domain=${1:-} render=${2:-} issuer=${3:-} client=${4:-} mail_domains=${5:-}
host='^[a-z0-9-]+(\.[a-z0-9-]+)+$'
{ [[ "$domain" =~ $host ]] && [[ "$render" =~ $host ]] && [ "$domain" != "$render" ]; } || {
  echo "usage: $0 HOSTNAME RENDER_HOSTNAME ISSUER CLIENT_ID [MAIL_DOMAIN,...] (two different host names, lowercase, without https://)" >&2
  exit 1
}
[[ "$issuer" =~ ^https://[^[:space:]\'\"]+$ ]] || { echo "ISSUER must be the https:// address of your identity provider" >&2; exit 1; }
[[ "$client" =~ ^[^[:space:]\'\"]+$ ]] || { echo "CLIENT_ID is missing" >&2; exit 1; }
[[ "$mail_domains" =~ ^[a-z0-9.,-]*$ ]] || { echo "mail domains: lowercase, separated by commas, without spaces" >&2; exit 1; }
[ "$issuer" != https://accounts.google.com ] || [ -n "$mail_domains" ] || { echo "Google as issuer needs your mail domains" >&2; exit 1; }
[ -e .env ] || { echo "run setup.sh first" >&2; exit 1; }
[ ! -e artifacts.env ] || { echo "artifacts.env exists" >&2; exit 1; }

manifest=$(ls ../../manifest/*.yaml | sort -V | tail -n 1)
field() { awk -v key="$1:" '$1 == "artifacts:" { found = 1 } found && $1 == key { print $2; exit }' "$manifest"; }
[ -n "$(field digest)" ] || { echo "the newest stack version ($(basename "$manifest" .yaml)) does not contain artifacts yet" >&2; exit 1; }
image="$(field image):$(field version)@$(field digest)"

# An older Weldall refuses the registration: it does not know the scopes for groups.
weldall=$(sed -n 's/^WELDALL_IMAGE=[^@]*:\([0-9][0-9.]*\)@.*/\1/p' .env | tail -n 1)
[ "$(printf '%s\n' 0.28.0 "$weldall" | sort -V | head -n 1)" = 0.28.0 ] || { echo "artifacts needs Weldall 0.28.0 or newer, .env has ${weldall:-an unknown version}: upgrade Weldall first" >&2; exit 1; }

umask 077
tmp=$(mktemp -d .artifacts.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
password=$(openssl rand -hex 32)
docker run --rm -i -e DOMAIN="$domain" node:24-slim node - > "$tmp/out" < artifacts-keys.js

# A database user of its own, without rights on Weldall's tables. The password goes in through stdin.
docker compose exec -T postgres psql -U weldall -d postgres -v ON_ERROR_STOP=1 -q <<SQL
SELECT 'CREATE ROLE artifacts LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'artifacts') \\gexec
ALTER ROLE artifacts PASSWORD '$password';
SELECT 'CREATE DATABASE artifacts OWNER artifacts' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'artifacts') \\gexec
SQL

mkdir -p weldall-config
sed '1,/^---$/d' "$tmp/out" > weldall-config/artifacts.yml
{
  sed '/^---$/,$d' "$tmp/out"
  echo "ARTIFACTS_DATABASE_URL=postgresql://artifacts:$password@postgres:5432/artifacts"
  echo "ARTIFACTS_OIDC_ISSUER='$issuer'"
  echo "ARTIFACTS_OIDC_CLIENT_ID='$client'"
  [ -z "$mail_domains" ] || echo "ARTIFACTS_ALLOWED_EMAIL_DOMAINS=$mail_domains"
} > "$tmp/env"
# Keeps the model app, if it is switched on.
files=$(sed -n 's/^COMPOSE_FILE=//p' .env | tail -n 1)
{
  sed '/^COMPOSE_FILE=/d' .env
  echo "COMPOSE_FILE=${files:-compose.yaml}:compose.artifacts.yaml"
  echo "ARTIFACTS_DOMAIN=$domain"
  echo "ARTIFACTS_RENDER_DOMAIN=$render"
  echo "ARTIFACTS_IMAGE=$image"
} > "$tmp/dotenv"
mv "$tmp/env" artifacts.env
mv "$tmp/dotenv" .env
echo "Prepared https://$domain and https://$render with $image"
