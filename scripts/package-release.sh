#!/usr/bin/env bash

set -euo pipefail
IFS=$'\n\t'

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
ROOT_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd -P)
DIST_DIR="$ROOT_DIR/dist"
RELEASE_DIR="$ROOT_DIR/release"
VERSION=''
MAP_FILE="$ROOT_DIR/scripts/engine-checksums.json"

fail() {
  printf 'package-release: %s\n' "$*" >&2
  exit 1
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dist)
      [[ $# -ge 2 ]] || fail '--dist requires a directory'
      DIST_DIR=$2
      shift 2
      ;;
    --out)
      [[ $# -ge 2 ]] || fail '--out requires a directory'
      RELEASE_DIR=$2
      shift 2
      ;;
    --version)
      [[ $# -ge 2 ]] || fail '--version requires a version'
      VERSION=$2
      shift 2
      ;;
    -h | --help)
      printf '%s\n' 'Usage: scripts/package-release.sh [--dist DIR] [--out DIR] [--version X.Y.Z]'
      exit 0
      ;;
    *)
      fail "unknown option: $1"
      ;;
  esac
done

command -v jq >/dev/null 2>&1 || fail 'jq is required'
command -v sha256sum >/dev/null 2>&1 || fail 'sha256sum is required'
[[ -f $MAP_FILE ]] || fail "pinned checksum map is missing: $MAP_FILE"
[[ -n $VERSION ]] || VERSION=$(jq -r '.version // empty' "$MAP_FILE")
[[ $VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "invalid release version: $VERSION"
[[ -d $DIST_DIR ]] || fail "artifact directory does not exist: $DIST_DIR"

mkdir -p -- "$RELEASE_DIR"
for target in x86_64-unknown-linux-musl aarch64-unknown-linux-musl; do
  asset="itsy-calendar-engine-${target}"
  [[ -f $DIST_DIR/$asset && ! -L $DIST_DIR/$asset ]] || fail "missing release artifact: $asset"
  cp -- "$DIST_DIR/$asset" "$RELEASE_DIR/$asset"
  chmod 755 -- "$RELEASE_DIR/$asset"
done

(cd "$RELEASE_DIR" && sha256sum itsy-calendar-engine-x86_64-unknown-linux-musl itsy-calendar-engine-aarch64-unknown-linux-musl > SHA256SUMS)

command -v cargo >/dev/null 2>&1 || fail 'cargo is required to generate the SBOM'
cargo_metadata=$(cargo metadata --manifest-path "$ROOT_DIR/engine/Cargo.toml" --locked --format-version 1)
printf '%s\n' "$cargo_metadata" >"$RELEASE_DIR/sbom.cargo.json"
cargo_version=$(jq -r '.packages[] | select(.name == "itsy-calendar-engine") | .version' <<<"$cargo_metadata")
[[ $cargo_version == "$VERSION" ]] || fail "Cargo.toml version $cargo_version does not match release version $VERSION"

[[ $(jq -r '.version' "$MAP_FILE") == "$VERSION" ]] || fail 'checksum map version does not match release version'
while IFS= read -r checksum_line; do
  digest=${checksum_line%% *}
  asset=${checksum_line##*  }
  target=${asset#itsy-calendar-engine-}
  pinned=$(jq -r --arg target "$target" '.[$target] // empty' "$MAP_FILE")
  [[ $pinned == "$digest" ]] || fail "checksum map does not pin $target to $digest"
done <"$RELEASE_DIR/SHA256SUMS"

printf '%s\n' "release package ready: $RELEASE_DIR"
