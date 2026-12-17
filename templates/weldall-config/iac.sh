#!/usr/bin/env bash
# Runs the Weldall CLI as the machine client "iac", for example: ./iac.sh plan
# The key pair stays outside this repository, in the folder WELDALL_IAC_KEYS.
set -euo pipefail
cd "$(dirname "$0")"
keys=${WELDALL_IAC_KEYS:-$HOME/.weldall-iac/$(basename "$PWD")}
export WELDALL_M2M_CLIENT_ID=iac WELDALL_M2M_KID=iac-1
WELDALL_M2M_PRIVATE_JWK=$(cat "$keys/private.jwk")
WELDALL_M2M_PUBLIC_JWK=$(cat "$keys/public.jwk")
export WELDALL_M2M_PRIVATE_JWK WELDALL_M2M_PUBLIC_JWK
exec weldall "$@"
