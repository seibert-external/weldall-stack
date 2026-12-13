#!/usr/bin/env bash
# Generates the registry's keys and pipes them into Secret Manager. Nothing is printed or
# written to disk. A key that already has a version is kept.
#
# Usage: registry-keys.sh PROJECT_ID [--github]
#   --github  also the key for git credentials (registry with a GitHub App)
# Needs: gcloud, node.
set -euo pipefail
project=${1:?Usage: $0 PROJECT_ID [--github]}
github=${2:-}

has_version() {
  local versions
  # --verbosity=error hides the warning gcloud prints when the filter meets an empty list.
  versions=$(gcloud secrets versions list "$1" --project "$project" --filter="state=ENABLED" \
    --limit=1 --format="value(name)" --verbosity=error) || exit 1
  [ -n "$versions" ]
}

add() { gcloud secrets versions add "$1" --project "$project" --data-file=- --format=none; }

key_pair() {
  local private="registry-$1-private-jwk" public="registry-$1-public-jwk" have=0
  if has_version "$private"; then have=$((have + 1)); fi
  if has_version "$public"; then have=$((have + 1)); fi
  case "$have" in
    2) echo "registry $1 key pair: keeping it"; return ;;
    1) echo "registry $1 key pair: only one half has a version. Resolve this by hand." >&2; exit 1 ;;
  esac
  node -e '
    const { privateKey } = require("node:crypto").generateKeyPairSync("ec", { namedCurve: "P-256" });
    process.stdout.write(JSON.stringify(privateKey.export({ format: "jwk" })));' |
    {
      private_jwk=$(cat)
      printf '%s' "$private_jwk" | add "$private"
      printf '%s' "$private_jwk" | node -e '
        const { d, ...publicJwk } = JSON.parse(require("node:fs").readFileSync(0, "utf8"));
        process.stdout.write(JSON.stringify(publicJwk));' | add "$public"
    }
  echo "registry $1 key pair: added"
}

key_pair signing
key_pair machine

if [ "$github" = --github ]; then
  if has_version registry-git-credential-key; then
    echo "registry git credential key: keeping it"
  else
    node -e 'process.stdout.write(require("node:crypto").randomBytes(32).toString("base64"))' |
      add registry-git-credential-key
    echo "registry git credential key: added"
  fi
fi
