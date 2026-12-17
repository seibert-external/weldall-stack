#!/usr/bin/env bash
# Writes .env for compose.yaml: the domain, the Weldall image of the newest stack version
# and freshly generated secrets. Prints no secret. Runs once; it never overwrites .env.
#
#   ./setup.sh weldall.example.com
set -euo pipefail
cd "$(dirname "$0")"

domain=${1:-}
[[ "$domain" =~ ^[a-z0-9-]+(\.[a-z0-9-]+)+$ ]] || { echo "usage: $0 HOSTNAME (lowercase, without https://)" >&2; exit 1; }
[ ! -e .env ] || { echo ".env exists; its keys must not change while the installation exists" >&2; exit 1; }

manifest=$(ls ../../manifest/*.yaml | sort -V | tail -n 1)
field() { awk -v key="$1:" '$1 == "weldall:" { found = 1 } found && $1 == key { print $2; exit }' "$manifest"; }
image="$(field image):$(field version)@$(field digest)"

umask 077
tmp=$(mktemp .env.XXXXXX)
trap 'rm -f "$tmp"' EXIT
{
  echo "WELDALL_DOMAIN=$domain"
  echo "WELDALL_IMAGE=$image"
  docker run --rm -i node:24-slim node - < weldall-keys.js
} > "$tmp"
mv "$tmp" .env
echo "Wrote .env for https://$domain with $image"
