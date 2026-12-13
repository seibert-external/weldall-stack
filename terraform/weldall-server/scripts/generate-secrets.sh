#!/usr/bin/env bash
# Adds the first version of each Weldall secret, directly in Secret Manager.
#
# Terraform creates the secrets without a version (stage 1), so no secret value ever
# appears in the Terraform state or plan. This script generates the values locally
# with Node.js and pipes each one to "gcloud secrets versions add". Nothing is printed;
# the only file is a mode-600 temp file that is removed on exit.
#
# Repeatable: a secret that already has an enabled version is never touched, because
# replacing a value breaks the installation (a new signing key invalidates issued
# assertions, a new encryption key makes stored credentials unreadable).
#
# Usage: generate-secrets.sh --project PROJECT_ID
# Needs: gcloud, node, jq.
set -euo pipefail
umask 077

usage() { echo "Usage: $0 --project PROJECT_ID" >&2; exit 2; }

project=""
while [ $# -gt 0 ]; do
  case "$1" in
    --project) project="${2:-}"; shift 2 ;;
    *) usage ;;
  esac
done
[ -n "$project" ] || usage

for tool in gcloud node jq; do
  command -v "$tool" >/dev/null 2>&1 || { echo "$tool is missing." >&2; exit 1; }
done

secrets="weldall-better-auth-secret weldall-setup-token weldall-credential-encryption-key
weldall-connector-kek weldall-signing-private-jwk weldall-signing-public-jwk weldall-signing-kid"

missing=" "
for name in $secrets; do
  if ! gcloud secrets describe "$name" --project "$project" --format="value(name)" >/dev/null 2>&1; then
    echo "Secret ${name} does not exist. Run stage 1 (terraform apply with deploy_services = false) first." >&2
    exit 1
  fi
  # Lists version metadata only; never reads a value. --verbosity=error hides the
  # warning gcloud prints when the filter meets an empty list; a failed lookup still
  # stops the script (set -e), so it never leads to an extra version.
  enabled=$(gcloud secrets versions list "$name" --project "$project" \
    --filter="state=ENABLED" --limit=1 --format="value(name)" --verbosity=error)
  if [ -n "$enabled" ]; then
    echo "${name}: has an enabled version, keeping it"
  else
    missing="${missing}${name} "
  fi
done

# The key pair and its KID belong together; never generate only part of them.
signing_missing=0
for name in weldall-signing-private-jwk weldall-signing-public-jwk weldall-signing-kid; do
  case "$missing" in *" ${name} "*) signing_missing=$((signing_missing + 1)) ;; esac
done
if [ "$signing_missing" -ne 0 ] && [ "$signing_missing" -ne 3 ]; then
  echo "Only part of the signing secrets has a version. Resolve this by hand before continuing." >&2
  exit 1
fi

if [ "$missing" = " " ]; then
  echo "All secrets have a version. Nothing to do."
  exit 0
fi

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
chmod 600 "$tmp"
node -e '
const { generateKeyPairSync, randomBytes, randomUUID } = require("node:crypto");
const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
process.stdout.write(JSON.stringify({
  "weldall-better-auth-secret": randomBytes(32).toString("base64url"),
  "weldall-setup-token": randomBytes(32).toString("base64url"),
  "weldall-credential-encryption-key": randomBytes(32).toString("base64"),
  "weldall-connector-kek": randomBytes(32).toString("base64"),
  "weldall-signing-private-jwk": JSON.stringify(privateKey.export({ format: "jwk" })),
  "weldall-signing-public-jwk": JSON.stringify(publicKey.export({ format: "jwk" })),
  "weldall-signing-kid": randomUUID(),
}));' > "$tmp"

for name in $secrets; do
  case "$missing" in
    *" ${name} "*)
      # jq -j: no trailing newline in the value.
      jq -j --arg k "$name" '.[$k]' "$tmp" \
        | gcloud secrets versions add "$name" --project "$project" --data-file=- --format=none
      echo "${name}: version added"
      ;;
  esac
done
