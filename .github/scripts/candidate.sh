#!/usr/bin/env bash
# Writes manifest/<next stack version>.yaml when Docker Hub has a newer X.Y.Z release of
# an image, or npm a newer @weldall/cli, than the latest manifest. Prints the new file,
# or nothing when the latest manifest is current.
#
# A part whose image carries the label ai.weldall.requires-weldall with a version newer
# than the candidate's Weldall stays at its current version.
#
# Needs: curl, jq, yq (mikefarah), skopeo, npm.
set -euo pipefail
cd "$(dirname "$0")/../.."

latest=$(ls manifest/*.yaml | sort -V | tail -n 1)
new=$(mktemp)
cp "$latest" "$new"
trap 'rm -f "$new"' EXIT
# Notes describe the upgrade to one stack version and are written by hand.
yq -i 'del(.["upgrade-notes"])' "$new"

hub=https://hub.docker.com/v2/namespaces/seibertgroup/repositories
semver='^[0-9]+\.[0-9]+\.[0-9]+$'

newest_tag() {
  curl -fsS "$hub/$1/tags?page_size=100" | jq -r '.results[].name' | grep -E "$semver" | sort -V | tail -n 1
}

tag_digest() {
  local digest
  digest=$(curl -fsS "$hub/$1/tags/$2" | jq -r .digest)
  [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "unexpected digest for $1:$2" >&2; exit 1; }
  echo "$digest"
}

requires_weldall() {
  skopeo inspect --override-os linux --override-arch amd64 "docker://docker.io/seibertgroup/$1@$2" \
    | jq -r '.Labels["ai.weldall.requires-weldall"] // empty'
}

newer() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n 1)" = "$2" ]; }

weldall=$(yq .images.weldall.version "$new")
for part in weldall registry model-app artifacts; do
  # A new part enters a manifest by hand (manifest/README.md, "Add a part").
  [ "$(PART=$part yq '.images | has(strenv(PART))' "$new")" = true ] || continue
  repo=$(yq ".images.\"$part\".image" "$new")
  repo=${repo#docker.io/seibertgroup/}
  current=$(yq ".images.\"$part\".version" "$new")
  tag=$(newest_tag "$repo")
  newer "$current" "$tag" || continue
  digest=$(tag_digest "$repo" "$tag")
  if [ "$part" = weldall ]; then
    weldall=$tag
  else
    required=$(requires_weldall "$repo" "$digest")
    [ -z "$required" ] || [[ "$required" =~ $semver ]] || { echo "unexpected label on $repo:$tag" >&2; exit 1; }
    if [ -n "$required" ] && newer "$weldall" "$required"; then
      echo "$part $tag requires Weldall $required, candidate has $weldall: kept at $current" >&2
      continue
    fi
  fi
  TAG=$tag DIGEST=$digest yq -i ".images.\"$part\".version = strenv(TAG) | .images.\"$part\".digest = strenv(DIGEST)" "$new"
done

cli=$(npm view @weldall/cli version)
[[ "$cli" =~ $semver ]] || { echo "unexpected CLI version: $cli" >&2; exit 1; }
newer "$(yq .cli "$new")" "$cli" && CLI=$cli yq -i '.cli = strenv(CLI)' "$new"

if cmp -s <(yq 'del(.stack) | del(.["upgrade-notes"])' "$latest") <(yq 'del(.stack)' "$new"); then
  exit 0
fi

# Stack versions are YEAR.MONTH.N, N counting up within the month.
month=$(date -u +%Y.%-m)
last=$(yq .stack "$latest")
if [ "${last%.*}" = "$month" ]; then stack="$month.$((${last##*.} + 1))"; else stack="$month.1"; fi
STACK=$stack yq -i '.stack = strenv(STACK)' "$new"
mv "$new" "manifest/$stack.yaml"
echo "manifest/$stack.yaml"
