#!/usr/bin/env bash
# Step 6: the seven Weldall secrets in Secret Manager (guide step 5, without
# weldall-postgres-url: POSTGRES_URL has no password and is a plain variable).
#
# Values are generated locally, written to Secret Manager through stdin and never
# printed. The only file is a mode-600 temp file that the trap removes.
# Repeatable: an existing secret is never replaced (replacing it would break the
# installation), only its access binding is set again.
set -euo pipefail
cd "$(dirname "$0")"
. ./env.sh
umask 077

exists() {
  gcloud secrets describe "$1" --format="value(name)" >/dev/null 2>&1
}

missing=""
for name in weldall-better-auth-secret weldall-setup-token weldall-credential-encryption-key \
            weldall-connector-kek weldall-signing-private-jwk weldall-signing-public-jwk \
            weldall-signing-kid; do
  if exists "$name"; then
    echo "secret ${name} exists, keeping it"
  else
    missing="${missing} ${name} "
  fi
done

# The key pair and its KID belong together; never generate only part of them.
signing_missing=0
for name in weldall-signing-private-jwk weldall-signing-public-jwk weldall-signing-kid; do
  case "$missing" in *" ${name} "*) signing_missing=$((signing_missing + 1)) ;; esac
done
if [ "$signing_missing" -ne 0 ] && [ "$signing_missing" -ne 3 ]; then
  echo "Only part of the signing secrets exists. Resolve this by hand before continuing." >&2
  exit 1
fi

if [ -n "$missing" ]; then
  step "Generate and store missing secrets"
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

  for name in weldall-better-auth-secret weldall-setup-token weldall-credential-encryption-key \
              weldall-connector-kek weldall-signing-private-jwk weldall-signing-public-jwk \
              weldall-signing-kid; do
    case "$missing" in
      *" ${name} "*)
        # jq -j: no trailing newline in the secret value.
        jq -j --arg k "$name" '.[$k]' "$tmp" | gcloud secrets create "$name" \
          --replication-policy user-managed --locations "$REGION" --data-file=- --format=none
        echo "created ${name}"
        ;;
    esac
  done
  rm -f "$tmp"
fi

step "Let ${RUN_SA_NAME} read the secrets"
for name in weldall-better-auth-secret weldall-setup-token weldall-credential-encryption-key \
            weldall-connector-kek weldall-signing-private-jwk weldall-signing-public-jwk \
            weldall-signing-kid; do
  gcloud secrets add-iam-policy-binding "$name" \
    --member "serviceAccount:${RUN_SA}" \
    --role roles/secretmanager.secretAccessor --format=none
  echo "accessor on ${name}"
done

gcloud secrets list --filter="name~weldall-" --format="table(name.basename(),createTime)"
