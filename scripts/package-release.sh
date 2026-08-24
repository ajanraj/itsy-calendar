#!/usr/bin/env bash

set -euo pipefail
IFS=$'\n\t'

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
ROOT_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd -P)
DIST_DIR="$ROOT_DIR/dist"
RELEASE_DIR="$ROOT_DIR/release"
VERSION=''
TAG=''
SOURCE_COMMIT=''
MAP_FILE="$ROOT_DIR/scripts/engine-checksums.json"
STAGING_DIR=''

fail() {
  printf 'package-release: %s\n' "$*" >&2
  exit 1
}

cleanup() {
  if [[ -n $STAGING_DIR && -d $STAGING_DIR ]]; then
    rm -rf -- "$STAGING_DIR"
  fi
}
trap cleanup EXIT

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
    --tag)
      [[ $# -ge 2 ]] || fail '--tag requires a tag'
      TAG=$2
      shift 2
      ;;
    --source-commit)
      [[ $# -ge 2 ]] || fail '--source-commit requires a commit'
      SOURCE_COMMIT=$2
      shift 2
      ;;
    -h | --help)
      printf '%s\n' 'Usage: scripts/package-release.sh [--dist DIR] [--out DIR] [--version X.Y.Z] [--tag vX.Y.Z --source-commit SHA]'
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

if [[ -n $SOURCE_COMMIT && -z $TAG ]]; then
  fail '--source-commit requires --tag'
fi
if [[ -n $TAG ]]; then
  [[ $TAG =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "invalid release tag: $TAG"
  [[ ${TAG#v} == "$VERSION" ]] || fail "release tag $TAG does not match release version $VERSION"
  command -v git >/dev/null 2>&1 || fail 'git is required to verify the release tag'
  head_commit=$(git -C "$ROOT_DIR" rev-parse --verify HEAD 2>/dev/null) || fail 'could not resolve the checked-out source commit'
  tag_commit=$(git -C "$ROOT_DIR" rev-parse --verify "refs/tags/${TAG}^{commit}" 2>/dev/null) || fail "could not resolve release tag: $TAG"
  [[ $head_commit == "$tag_commit" ]] || fail "checked-out source $head_commit does not match release tag $TAG ($tag_commit)"
  if [[ -n $SOURCE_COMMIT ]]; then
    [[ $SOURCE_COMMIT =~ ^[0-9a-fA-F]{40}$ ]] || fail "invalid source commit: $SOURCE_COMMIT"
    source_commit=$(git -C "$ROOT_DIR" rev-parse --verify "${SOURCE_COMMIT}^{commit}" 2>/dev/null) ||
      fail "could not resolve source commit: $SOURCE_COMMIT"
    [[ $head_commit == "$source_commit" ]] || fail "checked-out source $head_commit does not match source commit $source_commit"
  fi
fi

command -v cargo >/dev/null 2>&1 || fail 'cargo is required to generate the SBOM'
cargo_metadata=$(cargo metadata --manifest-path "$ROOT_DIR/engine/Cargo.toml" --locked --format-version 1)
cargo_version=$(jq -r '.packages[] | select(.name == "itsy-calendar-engine") | .version' <<<"$cargo_metadata")
[[ $cargo_version == "$VERSION" ]] || fail "Cargo.toml version $cargo_version does not match release version $VERSION"
[[ $(jq -r '.version' "$MAP_FILE") == "$VERSION" ]] || fail 'checksum map version does not match release version'

checksum_lines=()
for target in x86_64-unknown-linux-musl aarch64-unknown-linux-musl; do
  asset="itsy-calendar-engine-${target}"
  [[ -f $DIST_DIR/$asset && ! -L $DIST_DIR/$asset ]] || fail "missing release artifact: $asset"
  digest=$(sha256sum "$DIST_DIR/$asset")
  digest=${digest%% *}
  pinned=$(jq -r --arg target "$target" '.[$target] // empty' "$MAP_FILE")
  [[ $pinned == "$digest" ]] || fail "checksum map does not pin $target to $digest"
  checksum_lines+=("$digest  $asset")
done

[[ ! -e $RELEASE_DIR ]] || fail "release output already exists: $RELEASE_DIR"
release_parent=$(dirname -- "$RELEASE_DIR")
release_name=$(basename -- "$RELEASE_DIR")
mkdir -p -- "$release_parent"
STAGING_DIR=$(mktemp -d "$release_parent/.${release_name}.tmp.XXXXXX")
for target in x86_64-unknown-linux-musl aarch64-unknown-linux-musl; do
  asset="itsy-calendar-engine-${target}"
  cp -- "$DIST_DIR/$asset" "$STAGING_DIR/$asset"
  chmod 755 -- "$STAGING_DIR/$asset"
done
printf '%s\n' "${checksum_lines[@]}" >"$STAGING_DIR/SHA256SUMS"
printf '%s\n' "$cargo_metadata" >"$STAGING_DIR/sbom.cargo.json"
mv -- "$STAGING_DIR" "$RELEASE_DIR"
STAGING_DIR=''

printf '%s\n' "release package ready: $RELEASE_DIR"
