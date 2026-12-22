#!/usr/bin/env bash
# Generates keys of a part (registry, model app, artifacts) and pipes them into Secret Manager.
# Nothing is printed or written to disk. A key that already has a version is kept.
#
# Usage: part-keys.sh PROJECT_ID [--pair PRIVATE_SECRET PUBLIC_SECRET]... [--key SECRET]...
#   --pair  a P-256 key pair: the private JWK into one secret, its public half into the other
#   --key   32 random bytes, base64
# Needs: gcloud, node.
set -euo pipefail
project=${1:?Usage: $0 PROJECT_ID [--pair PRIVATE PUBLIC]... [--key SECRET]...}
shift

has_version() {
  local versions
  # --verbosity=error hides the warning gcloud prints when the filter meets an empty list.
  versions=$(gcloud secrets versions list "$1" --project "$project" --filter="state=ENABLED" \
    --limit=1 --format="value(name)" --verbosity=error) || exit 1
  [ -n "$versions" ]
}

add() { gcloud secrets versions add "$1" --project "$project" --data-file=- --format=none; }

pair() {
  local have=0
  if has_version "$1"; then have=$((have + 1)); fi
  if has_version "$2"; then have=$((have + 1)); fi
  case "$have" in
    2) echo "$1: keeping it"; return ;;
    1) echo "$1: only one half of the pair has a version. Resolve this by hand." >&2; exit 1 ;;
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

key() {
  if has_version "$1"; then
    echo "$1: keeping it"
    return
  fi
  node -e 'process.stdout.write(require("node:crypto").randomBytes(32).toString("base64"))' | add "$1"
  echo "$1: added"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --pair) pair "${2:?}" "${3:?}"; shift 3 ;;
    --key) key "${2:?}"; shift 2 ;;
    *) echo "Unknown argument $1" >&2; exit 2 ;;
  esac
done
