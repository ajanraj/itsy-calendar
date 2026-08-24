#!/usr/bin/env bash

set -euo pipefail
IFS=$'\n\t'

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
ROOT_DIR=$(cd -- "$SCRIPT_DIR/../.." && pwd -P)
TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/itsy-calendar-release.XXXXXX")
trap 'rm -rf -- "$TEST_ROOT"' EXIT

fail() {
  printf 'release boundary test: %s\n' "$*" >&2
  exit 1
}

expect_failure() {
  local expected=$1
  shift
  if output=$("$@" 2>&1); then
    fail "command unexpectedly succeeded: $*"
  fi
  [[ $output == *"$expected"* ]] || fail "failure did not mention '$expected': $output"
}

fixture="$TEST_ROOT/plugin"
mkdir -p "$fixture/scripts" "$fixture/engine/src" "$fixture/dist"
cp "$ROOT_DIR/scripts/package-release.sh" "$fixture/scripts/package-release.sh"
cp "$ROOT_DIR/engine/Cargo.toml" "$ROOT_DIR/engine/Cargo.lock" "$fixture/engine/"
printf '%s\n' 'fn main() {}' >"$fixture/engine/src/main.rs"
printf '%s\n' 'x86 engine fixture' >"$fixture/dist/itsy-calendar-engine-x86_64-unknown-linux-musl"
printf '%s\n' 'aarch64 engine fixture' >"$fixture/dist/itsy-calendar-engine-aarch64-unknown-linux-musl"
x86_digest=$(sha256sum "$fixture/dist/itsy-calendar-engine-x86_64-unknown-linux-musl" | awk '{print $1}')
arm_digest=$(sha256sum "$fixture/dist/itsy-calendar-engine-aarch64-unknown-linux-musl" | awk '{print $1}')
jq -n --arg x86 "$x86_digest" --arg arm "$arm_digest" '{
  version: "0.2.1",
  "x86_64-unknown-linux-musl": $x86,
  "aarch64-unknown-linux-musl": $arm
}' >"$fixture/scripts/engine-checksums.json"

git -C "$fixture" init --quiet
git -C "$fixture" config user.name 'Release Test'
git -C "$fixture" config user.email 'release-test@example.invalid'
git -C "$fixture" add .
git -C "$fixture" commit --quiet -m 'release fixture'
git -C "$fixture" tag -a v0.2.1 -m 'v0.2.1'
tag_object=$(git -C "$fixture" rev-parse v0.2.1)

"$fixture/scripts/package-release.sh" \
  --dist "$fixture/dist" \
  --out "$fixture/release" \
  --version 0.2.1 \
  --tag v0.2.1 \
  --source-commit "$tag_object" >/dev/null
[[ -f $fixture/release/SHA256SUMS ]] || fail 'successful package omitted SHA256SUMS'
grep -Fq "$x86_digest" "$fixture/release/SHA256SUMS" || fail 'x86 digest missing from package'
grep -Fq "$arm_digest" "$fixture/release/SHA256SUMS" || fail 'aarch64 digest missing from package'

expect_failure 'does not match release version' \
  "$fixture/scripts/package-release.sh" --dist "$fixture/dist" --out "$fixture/rejected" \
  --version 0.2.1 --tag v0.2.2 --source-commit "$tag_object"
[[ ! -e $fixture/rejected ]] || fail 'rejected package left partial release output'

jq '."x86_64-unknown-linux-musl" = ("0" * 64)' "$fixture/scripts/engine-checksums.json" >"$fixture/scripts/wrong-checksums.json"
mv -- "$fixture/scripts/wrong-checksums.json" "$fixture/scripts/engine-checksums.json"
expect_failure 'checksum map does not pin x86_64-unknown-linux-musl' \
  "$fixture/scripts/package-release.sh" --dist "$fixture/dist" --out "$fixture/rejected" \
  --version 0.2.1 --tag v0.2.1 --source-commit "$tag_object"
[[ ! -e $fixture/rejected ]] || fail 'checksum rejection left partial release output'
jq --arg x86 "$x86_digest" '."x86_64-unknown-linux-musl" = $x86' "$fixture/scripts/engine-checksums.json" >"$fixture/scripts/restored-checksums.json"
mv -- "$fixture/scripts/restored-checksums.json" "$fixture/scripts/engine-checksums.json"

printf '%s\n' changed >"$fixture/source-marker"
git -C "$fixture" add source-marker
git -C "$fixture" commit --quiet -m 'move source past tag'
head_commit=$(git -C "$fixture" rev-parse HEAD)
expect_failure 'does not match release tag' \
  "$fixture/scripts/package-release.sh" --dist "$fixture/dist" --out "$fixture/rejected" \
  --version 0.2.1 --tag v0.2.1 --source-commit "$head_commit"

printf '%s\n' 'release boundary tests passed'
