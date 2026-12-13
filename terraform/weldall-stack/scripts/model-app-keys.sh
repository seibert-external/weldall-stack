#!/usr/bin/env bash
# Generates the model app's keys and pipes them into Secret Manager, the public halves of the
# two key pairs into secrets of their own. Nothing is printed or written to disk. A key that
# already has a version is kept.
#
# Usage: model-app-keys.sh PROJECT_ID
# Needs: gcloud, node.
set -euo pipefail
project=${1:?Usage: $0 PROJECT_ID}

has_version() {
  local versions
  versions=$(gcloud secrets versions list "$1" --project "$project" --filter="state=ENABLED" \
    --limit=1 --format="value(name)" --verbosity=error) || exit 1
  [ -n "$versions" ]
}

add() { gcloud secrets versions add "$1" --project "$project" --data-file=- --format=none; }

# $1 private secret, $2 public secret.
key_pair() {
  local have=0
  if has_version "$1"; then have=$((have + 1)); fi
  if has_version "$2"; then have=$((have + 1)); fi
  case "$have" in
    2) echo "$1: keeping it"; return ;;
    1) echo "$1: only one half has a version. Resolve this by hand." >&2; exit 1 ;;
  esac
  node -e '
    const { privateKey } = require("node:crypto").generateKeyPairSync("ec", { namedCurve: "P-256" });
    process.stdout.write(JSON.stringify(privateKey.export({ format: "jwk" })));' |
    {
      private_jwk=$(cat)
      printf '%s' "$private_jwk" | add "$1"
      printf '%s' "$private_jwk" | node -e '
        const { d, ...publicJwk } = JSON.parse(require("node:fs").readFileSync(0, "utf8"));
        process.stdout.write(JSON.stringify(publicJwk));' | add "$2"
    }
  echo "$1: added"
}

key_pair model-app-signing-jwk model-app-signing-public-jwk
key_pair model-app-machine-jwk model-app-machine-public-jwk

if has_version model-app-credential-key; then
  echo "model-app-credential-key: keeping it"
else
  node -e 'process.stdout.write(require("node:crypto").randomBytes(32).toString("base64"))' |
    add model-app-credential-key
  echo "model-app-credential-key: added"
fi
