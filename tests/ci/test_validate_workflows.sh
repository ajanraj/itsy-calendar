#!/usr/bin/env bash

set -euo pipefail
IFS=$'\n\t'

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
VALIDATOR="$SCRIPT_DIR/../../scripts/validate-workflows.sh"
TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/itsy-calendar-workflows.XXXXXX")
trap 'rm -rf -- "$TEST_ROOT"' EXIT

fail() {
  printf 'workflow validator test: %s\n' "$*" >&2
  exit 1
}

write_workflow() {
  local path=$1
  shift
  mkdir -p -- "$(dirname -- "$path")"
  printf '%s\n' "$@" >"$path"
}

run_validator() {
  local root=$1
  set +e
  validator_output=$("$VALIDATOR" "$root" 2>&1)
  validator_status=$?
  set -e
}

expect_success() {
  local root=$1
  run_validator "$root"
  if ((validator_status != 0)); then
    fail "validator rejected a valid fixture: $validator_output"
  fi
}

expect_failure() {
  local root=$1 expected=$2
  run_validator "$root"
  if ((validator_status == 0)); then
    fail "validator accepted an invalid fixture"
  fi
  [[ $validator_output == *"$expected"* ]] ||
    fail "validator error did not mention '$expected': $validator_output"
}

checkout_sha=3d3c42e5aac5ba805825da76410c181273ba90b1
attest_sha=1e69f48acb82d1966a394da916b4c1698aa569d6

valid_root="$TEST_ROOT/valid"
write_workflow "$valid_root/.github/workflows/ci.yml" \
  'name: CI' \
  'on: push' \
  'jobs:' \
  '  checks:' \
  '    steps:' \
  "      - uses: actions/checkout@$checkout_sha # v7.0.1" \
  '        run: |' \
  '          echo "uses: this is not a YAML action key"' \
  "      - { \"uses\": 'actions/attest@$attest_sha' } # v4.2.2"
expect_success "$valid_root"

mutable_root="$TEST_ROOT/mutable"
write_workflow "$mutable_root/.github/workflows/ci.yml" \
  'name: CI' \
  'jobs:' \
  '  checks:' \
  '    steps:' \
  '      - uses: actions/checkout@v7'
expect_failure "$mutable_root" 'actions/checkout@v7'

all_workflows_root="$TEST_ROOT/all-workflows"
write_workflow "$all_workflows_root/.github/workflows/ci.yml" \
  'name: CI' \
  'jobs:' \
  '  checks:' \
  '    steps:' \
  "      - uses: actions/checkout@$checkout_sha"
write_workflow "$all_workflows_root/.github/workflows/release.yaml" \
  'name: Release' \
  'jobs:' \
  '  release:' \
  '    steps:' \
  '      - uses: actions/checkout@stable'
expect_failure "$all_workflows_root" 'release.yaml:5'

malformed_root="$TEST_ROOT/malformed"
write_workflow "$malformed_root/.github/workflows/ci.yml" \
  'name: CI' \
  'jobs:' \
  '  checks:' \
  '    steps:' \
  '      - uses:'
expect_failure "$malformed_root" '<empty>'

wrong_owner_root="$TEST_ROOT/wrong-owner"
write_workflow "$wrong_owner_root/.github/workflows/ci.yml" \
  'name: CI' \
  'jobs:' \
  '  checks:' \
  '    steps:' \
  "      - uses: attacker/checkout@$checkout_sha"
expect_failure "$wrong_owner_root" 'approved immutable allowlist'

unknown_sha_root="$TEST_ROOT/unknown-sha"
write_workflow "$unknown_sha_root/.github/workflows/ci.yml" \
  'name: CI' \
  'jobs:' \
  '  checks:' \
  '    steps:' \
  '      - uses: actions/checkout@0123456789abcdef0123456789abcdef01234567'
expect_failure "$unknown_sha_root" 'approved immutable allowlist'

printf '%s\n' 'workflow validator tests passed'
