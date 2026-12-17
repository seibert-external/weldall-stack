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
  docker run --rm node:24-slim node -e '
    const { generateKeyPairSync, randomBytes, randomUUID } = require("node:crypto");
    const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
    const jwk = (key) => JSON.stringify(key.export({ format: "jwk" }));
    const env = {
      POSTGRES_PASSWORD: randomBytes(32).toString("hex"),
      BETTER_AUTH_SECRET: randomBytes(32).toString("base64url"),
      WELDALL_SETUP_TOKEN: randomBytes(32).toString("base64url"),
      WELDALL_CREDENTIAL_ENCRYPTION_KEY: randomBytes(32).toString("base64"),
      WELDALL_CONNECTOR_KEK: randomBytes(32).toString("base64"),
      WELDALL_SIGNING_PRIVATE_JWK: jwk(privateKey),
      WELDALL_SIGNING_PUBLIC_JWK: jwk(publicKey),
      WELDALL_SIGNING_KID: randomUUID(),
    };
    for (const [name, value] of Object.entries(env)) console.log(`${name}=\u0027${value}\u0027`);'
} > "$tmp"
mv "$tmp" .env
echo "Wrote .env for https://$domain with $image"
