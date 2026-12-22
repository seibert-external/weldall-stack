#!/usr/bin/env bash
# Writes the Coolify variables of one application to a file: the domain, the image of the
# newest stack version and freshly generated secrets. Runs on your computer, needs Docker.
# Prints no secret and never overwrites a file.
#
#   ./setup.sh weldall weldall.example.com                         weldall.env
#   ./setup.sh model-app models.example.com weldall.example.com    model-app.env and model-app.yml
#   ./setup.sh artifacts artifacts.example.com weldall.example.com artifacts-render.example.com
#                                                                  artifacts.env and artifacts.yml
set -euo pipefail
cd "$(dirname "$0")"

part=${1:-} domain=${2:-} weldall=${3:-} render=${4:-}
host='^[a-z0-9-]+(\.[a-z0-9-]+)+$'
usage() { sed -n 's/^#   /  /p' "$0" >&2; exit 1; }
[[ "$domain" =~ $host ]] || usage
case "$part" in
  weldall) ;;
  model-app) [[ "$weldall" =~ $host ]] || usage ;;
  artifacts) { [[ "$weldall" =~ $host ]] && [[ "$render" =~ $host ]] && [ "$render" != "$domain" ]; } || usage ;;
  *) usage ;;
esac
[ ! -e "$part.env" ] || { echo "$part.env exists; its keys must not change while the installation exists" >&2; exit 1; }
[ "$part" = weldall ] || [ ! -e "$part.yml" ] || { echo "$part.yml exists; the installation already has its keys" >&2; exit 1; }

manifest=$(ls ../../manifest/*.yaml | sort -V | tail -n 1)
field() { awk -v part="$part:" -v key="$1:" '$1 == part { found = 1 } found && $1 == key { print $2; exit }' "$manifest"; }
[ -n "$(field digest)" ] || { echo "the newest stack version ($(basename "$manifest" .yaml)) does not contain $part yet" >&2; exit 1; }
image="$(field image):$(field version)@$(field digest)"

umask 077
tmp=$(mktemp -d .setup.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
docker run --rm -i -e DOMAIN="$domain" node:24-slim node - < "../weldall-server/$part-keys.js" > "$tmp/out"
{
  if [ "$part" = weldall ]; then
    echo "WELDALL_DOMAIN=$domain"
    echo "WELDALL_IMAGE=$image"
  elif [ "$part" = artifacts ]; then
    echo "ARTIFACTS_DOMAIN=$domain"
    echo "ARTIFACTS_RENDER_DOMAIN=$render"
    echo "WELDALL_DOMAIN=$weldall"
    echo "ARTIFACTS_IMAGE=$image"
    echo "POSTGRES_PASSWORD=$(openssl rand -hex 32)"
    echo "ARTIFACTS_OIDC_ISSUER="
    echo "ARTIFACTS_OIDC_CLIENT_ID="
    echo "ARTIFACTS_OIDC_CLIENT_SECRET="
    echo "ARTIFACTS_ALLOWED_EMAIL_DOMAINS="
  else
    echo "MODEL_APP_DOMAIN=$domain"
    echo "WELDALL_DOMAIN=$weldall"
    echo "MODEL_APP_IMAGE=$image"
    echo "POSTGRES_PASSWORD=$(openssl rand -hex 32)"
    echo "MODEL_APP_PROVIDERS='$(tr -s ' \n' ' ' < ../weldall-server/model-providers.example.json)'"
    echo "MODEL_APP_PROVIDER_SEIBERTGPT_API_KEY="
  fi
  sed '/^---$/,$d' "$tmp/out"
} > "$tmp/env"
# Coolify reads these comment lines as the flags of the variable below them.
sed 's/^/# coolify: literal buildtime=false\
/' "$tmp/env" > "$tmp/coolify"
[ "$part" = weldall ] || sed '1,/^---$/d' "$tmp/out" > "$part.yml"
mv "$tmp/coolify" "$part.env"
echo "Wrote $part.env for https://$domain with $image"
