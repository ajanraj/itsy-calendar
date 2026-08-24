#!/usr/bin/env bash

# The single-quoted strings in this file are literal source for fixture scripts.
# shellcheck disable=SC2016

set -euo pipefail
IFS=$'\n\t'

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
ROOT_DIR=$(cd -- "$SCRIPT_DIR/../.." && pwd -P)
SETUP="$ROOT_DIR/setup"
FIXTURE_SHELL="$SCRIPT_DIR/fixtures/shell.json"
SYSTEM_CURL=$(command -v curl)
TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/itsy-calendar-setup.XXXXXX")
trap 'rm -rf -- "$TEST_ROOT"' EXIT

fail() {
  printf 'setup fixture: %s\n' "$*" >&2
  exit 1
}

assert_file() {
  [[ -f $1 ]] || fail "expected file: $1"
}

assert_absent() {
  [[ ! -e $1 ]] || fail "expected absent path: $1"
}

assert_eq() {
  [[ $1 == "$2" ]] || fail "expected '$2', found '$1'"
}

assert_adjacent_lines() {
  local first=$1 second=$2 file=$3
  awk -v first="$first" -v second="$second" '
    previous == first && $0 == second { found = 1 }
    { previous = $0 }
    END { exit !found }
  ' "$file" || fail "expected adjacent arguments '$first' '$second' in $file"
}

assert_live_call() {
  grep -Fqx -- "$1" "$LIVE_CALL_LOG" || fail "expected live call: $1"
}

assert_live_call_count() {
  local call=$1 expected=$2 actual
  actual=$(grep -Fxc -- "$call" "$LIVE_CALL_LOG" || true)
  assert_eq "$actual" "$expected"
}

new_fixture() {
  FIXTURE=$TEST_ROOT/fixture-$1
  mkdir -p "$FIXTURE/config/omarchy" "$FIXTURE/data" "$FIXTURE/state" "$FIXTURE/fake-bin"
  export LIVE_CALL_LOG=$FIXTURE/live-call.log
  export LIVE_PLUGIN_STATE=$FIXTURE/live-plugin-state
  export LIVE_SHELL_CONFIG=$FIXTURE/config/omarchy/shell.json
  : >"$LIVE_CALL_LOG"
  printf '%s\n' true >"$LIVE_PLUGIN_STATE"
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    'case "${1:-}:${2:-}:${3:-}" in' \
    '  shell:reloadConfig:) printf "%s\\n" shell-reload >>"$LIVE_CALL_LOG"; printf "%s\\n" ok ;;' \
    '  shell:setPluginEnabled:*)' \
    '    printf "%s\\n" "plugin-${4:-}" >>"$LIVE_CALL_LOG"' \
    '    if [[ -f "$LIVE_SHELL_CONFIG" ]]; then' \
    '      live_temp="${LIVE_SHELL_CONFIG}.live-tmp"' \
    '      jq -c . "$LIVE_SHELL_CONFIG" >"$live_temp" && mv -f -- "$live_temp" "$LIVE_SHELL_CONFIG"' \
    '    fi' \
    '    if [[ ${4:-} == true && ${LIVE_FAIL_REENABLE:-0} == 1 ]]; then exit 1; fi' \
    '    printf "%s\\n" "${4:-}" >"$LIVE_PLUGIN_STATE"' \
    '    printf "%s\\n" ok ;;' \
    '  *) printf "%s\\n" ok ;;' \
    'esac' >"$FIXTURE/fake-bin/omarchy-shell"
  chmod 755 "$FIXTURE/fake-bin/omarchy-shell"
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    'case "${1:-}" in' \
    '  reload) printf "%s\\n" hypr-reload >>"$LIVE_CALL_LOG" ;;' \
    '  configerrors) printf "%s\\n" "no errors" ;;' \
    'esac' >"$FIXTURE/fake-bin/hyprctl"
  chmod 755 "$FIXTURE/fake-bin/hyprctl"
  cp "$FIXTURE_SHELL" "$FIXTURE/default-shell.json"
  export HOME=$FIXTURE
  export XDG_CONFIG_HOME=$FIXTURE/config
  export XDG_DATA_HOME=$FIXTURE/data
  export XDG_STATE_HOME=$FIXTURE/state
  export ITSY_CALENDAR_DEFAULT_SHELL_CONFIG=$FIXTURE/default-shell.json
  export ITSY_CALENDAR_SKIP_SHELL_IPC=1
  export PATH=$FIXTURE/fake-bin:/usr/bin:/bin
  unset ITSY_CALENDAR_ENGINE_URL ITSY_CALENDAR_ENGINE_SHA256 ITSY_CALENDAR_LATEST_VERSION
  unset ITSY_CALENDAR_RELEASE_API_URL FAKE_CURL_STATUS LIVE_FAIL_REENABLE
}

install_local() {
  "$SETUP" install --engine-path /bin/true >/dev/null
}

new_fixture install
install_local
assert_file "$XDG_DATA_HOME/itsy-calendar/bin/itsy-calendar-engine"
assert_file "$XDG_STATE_HOME/itsy-calendar/setup.json"
assert_eq "$(jq -r '[.bar.layout.left[], .bar.layout.center[], .bar.layout.right[]] | map(select(.id == "io.github.ajanraj.itsy-calendar")) | length' "$XDG_CONFIG_HOME/omarchy/shell.json")" 1
assert_eq "$(jq -r '.bar.centerAnchor' "$XDG_CONFIG_HOME/omarchy/shell.json")" io.github.ajanraj.itsy-calendar
assert_eq "$(jq -r '.bar.layout.center[1].format' "$XDG_CONFIG_HOME/omarchy/shell.json")" 'dddd HH:mm'
assert_file "$XDG_CONFIG_HOME/hypr/bindings.lua"
assert_file "$XDG_CONFIG_HOME/hypr/itsy-calendar.lua"
grep -Fqx -- 'require("hypr.itsy-calendar")' "$XDG_CONFIG_HOME/hypr/bindings.lua"
grep -Fqx -- 'hl.unbind(key)' "$XDG_CONFIG_HOME/hypr/itsy-calendar.lua"

# Engine-only updates preserve a full installation while advancing the
# compare-and-swap hash used by doctor, disable, and uninstall.
"$SETUP" install-engine --engine-path /bin/false >/dev/null
assert_eq "$(sha256sum "$XDG_DATA_HOME/itsy-calendar/bin/itsy-calendar-engine" | awk '{print $1}')" "$(sha256sum /bin/false | awk '{print $1}')"
assert_eq "$(jq -r '.status' "$XDG_STATE_HOME/itsy-calendar/setup.json")" installed
assert_eq "$(jq -r '.engine.ownedSha256' "$XDG_STATE_HOME/itsy-calendar/setup.json")" "$(sha256sum /bin/false | awk '{print $1}')"

# Shortcut updates normalize safe chords, reject shell/Lua syntax, and only
# mutate the uniquely owned fragment.
"$SETUP" shortcut 'ctrl + super + d' >/dev/null
grep -Fqx -- 'local key = "SUPER + CTRL + D"' "$XDG_CONFIG_HOME/hypr/itsy-calendar.lua"
assert_eq "$(jq -r '.hypr.shortcut' "$XDG_STATE_HOME/itsy-calendar/setup.json")" 'SUPER + CTRL + D'
shortcut_hash=$(sha256sum "$XDG_CONFIG_HOME/hypr/itsy-calendar.lua" | awk '{print $1}')
if "$SETUP" shortcut 'SUPER + CTRL + ALT + D; rm -rf /' >/dev/null 2>"$TEST_ROOT/shortcut.err"; then
  fail 'shortcut accepted unsafe chord'
fi
if "$SETUP" shortcut 'SUPER + CTRL + D\evil' >/dev/null 2>"$TEST_ROOT/shortcut-backslash.err"; then
  fail 'shortcut accepted a backslash'
fi
if "$SETUP" shortcut 'D' >/dev/null 2>"$TEST_ROOT/shortcut-no-modifier.err"; then
  fail 'shortcut accepted a chord without a modifier'
fi
assert_eq "$(sha256sum "$XDG_CONFIG_HOME/hypr/itsy-calendar.lua" | awk '{print $1}')" "$shortcut_hash"

# Disable and uninstall roll back every integration boundary immediately when
# an operation fails.  The injected failures model a command/config rejection
# after the corresponding atomic mutation; all owned bytes and the journal
# must remain in the pre-operation installed state.
assert_installed_state() {
  assert_eq "$(jq -r '.status' "$XDG_STATE_HOME/itsy-calendar/setup.json")" installed
  assert_eq "$(sha256sum "$XDG_CONFIG_HOME/omarchy/shell.json" | awk '{print $1}')" "$failed_shell_hash"
  assert_eq "$(sha256sum "$XDG_CONFIG_HOME/hypr/bindings.lua" | awk '{print $1}')" "$failed_bindings_hash"
  assert_eq "$(sha256sum "$XDG_CONFIG_HOME/hypr/itsy-calendar.lua" | awk '{print $1}')" "$failed_fragment_hash"
  assert_eq "$(sha256sum "$XDG_DATA_HOME/itsy-calendar/bin/itsy-calendar-engine" | awk '{print $1}')" "$failed_engine_hash"
}

failed_shell_hash=$(sha256sum "$XDG_CONFIG_HOME/omarchy/shell.json" | awk '{print $1}')
failed_bindings_hash=$(sha256sum "$XDG_CONFIG_HOME/hypr/bindings.lua" | awk '{print $1}')
failed_fragment_hash=$(sha256sum "$XDG_CONFIG_HOME/hypr/itsy-calendar.lua" | awk '{print $1}')
failed_engine_hash=$(sha256sum "$XDG_DATA_HOME/itsy-calendar/bin/itsy-calendar-engine" | awk '{print $1}')
for boundary in shell hypr plugin; do
  : >"$LIVE_CALL_LOG"
  printf '%s\n' true >"$LIVE_PLUGIN_STATE"
  if ITSY_CALENDAR_FAIL_AFTER="$boundary" "$SETUP" disable >"$TEST_ROOT/disable-$boundary.out" 2>"$TEST_ROOT/disable-$boundary.err"; then
    fail "disable unexpectedly ignored injected $boundary failure"
  fi
  assert_installed_state
  assert_eq "$(cat "$LIVE_PLUGIN_STATE")" true
  if [[ $boundary == plugin ]]; then
    assert_live_call plugin-false
    assert_live_call plugin-true
    assert_live_call shell-reload
  else
    assert_live_call_count plugin-false 0
    assert_live_call_count plugin-true 0
    assert_live_call_count shell-reload 0
  fi
done
"$SETUP" doctor >"$TEST_ROOT/live-rollback-doctor.out"
grep -Fq -- 'shell: structural ownership check passed' "$TEST_ROOT/live-rollback-doctor.out"

# Disable restores the stock clock and leaves runtime state untouched.
printf '%s\n' '{"deliveredAlerts":[]}' >"$XDG_STATE_HOME/itsy-calendar/runtime.json"
"$SETUP" disable >/dev/null
assert_eq "$(jq -r '.bar.layout.center[1].id' "$XDG_CONFIG_HOME/omarchy/shell.json")" omarchy.clock
assert_eq "$(jq -r '.bar.centerAnchor' "$XDG_CONFIG_HOME/omarchy/shell.json")" omarchy.clock
assert_file "$XDG_STATE_HOME/itsy-calendar/runtime.json"
assert_absent "$XDG_CONFIG_HOME/hypr/bindings.lua"
assert_absent "$XDG_CONFIG_HOME/hypr/itsy-calendar.lua"

# Re-enable from the disabled journal, then uninstall.  The user config did
# not exist before setup, so uninstall removes only the setup-created file.
install_local
failed_shell_hash=$(sha256sum "$XDG_CONFIG_HOME/omarchy/shell.json" | awk '{print $1}')
failed_bindings_hash=$(sha256sum "$XDG_CONFIG_HOME/hypr/bindings.lua" | awk '{print $1}')
failed_fragment_hash=$(sha256sum "$XDG_CONFIG_HOME/hypr/itsy-calendar.lua" | awk '{print $1}')
failed_engine_hash=$(sha256sum "$XDG_DATA_HOME/itsy-calendar/bin/itsy-calendar-engine" | awk '{print $1}')
for boundary in shell hypr engine journal; do
  : >"$LIVE_CALL_LOG"
  printf '%s\n' true >"$LIVE_PLUGIN_STATE"
  if ITSY_CALENDAR_FAIL_AFTER="$boundary" "$SETUP" uninstall >"$TEST_ROOT/uninstall-$boundary.out" 2>"$TEST_ROOT/uninstall-$boundary.err"; then
    fail "uninstall unexpectedly ignored injected $boundary failure"
  fi
  assert_installed_state
  assert_eq "$(cat "$LIVE_PLUGIN_STATE")" true
  if [[ $boundary == engine || $boundary == journal ]]; then
    assert_live_call_count shell-reload 2
    assert_live_call_count hypr-reload 2
  else
    assert_live_call_count shell-reload 0
    assert_live_call_count hypr-reload 0
  fi
done
"$SETUP" uninstall >/dev/null
assert_absent "$XDG_CONFIG_HOME/omarchy/shell.json"
assert_absent "$XDG_CONFIG_HOME/hypr/bindings.lua"
assert_absent "$XDG_CONFIG_HOME/hypr/itsy-calendar.lua"
assert_absent "$XDG_DATA_HOME/itsy-calendar/bin/itsy-calendar-engine"
assert_absent "$XDG_STATE_HOME/itsy-calendar/setup.json"
assert_file "$XDG_STATE_HOME/itsy-calendar/runtime.json"

# A live plugin re-enable failure leaves a recovery-required journal and keeps
# the pre-operation rollback backup for manual recovery.
new_fixture live-failure
install_local
export LIVE_FAIL_REENABLE=1
if ITSY_CALENDAR_FAIL_AFTER=plugin "$SETUP" disable >"$TEST_ROOT/live-failure.out" 2>"$TEST_ROOT/live-failure.err"; then
  fail 'disable unexpectedly ignored a live plugin restoration failure'
fi
assert_eq "$(jq -r '.status' "$XDG_STATE_HOME/itsy-calendar/setup.json")" recovery-required
recovery_backup=$(jq -r '.recovery.backupDir' "$XDG_STATE_HOME/itsy-calendar/setup.json")
[[ -d $recovery_backup ]] || fail 'live recovery backup was not retained'
assert_live_call plugin-false
assert_live_call plugin-true
unset LIVE_FAIL_REENABLE

# Disable does not own or remove the engine; an edited engine is retained.
new_fixture disable-engine
install_local
printf '%s\n' edited-engine >"$XDG_DATA_HOME/itsy-calendar/bin/itsy-calendar-engine"
"$SETUP" disable >/dev/null
assert_eq "$(jq -r '.bar.layout.center[1].id' "$XDG_CONFIG_HOME/omarchy/shell.json")" omarchy.clock
assert_eq "$(cat "$XDG_DATA_HOME/itsy-calendar/bin/itsy-calendar-engine")" edited-engine

# URI registration is opt-in and restores a prior handler only while ours is
# still current.  The fake xdg-mime is an argv-only fixture command.
new_fixture uri
export MIME_STATE=$FIXTURE/mime-handler
printf '%s\n' old-calendar.desktop >"$MIME_STATE"
printf '%s\n' \
  '#!/usr/bin/env bash' \
  'case "${1:-}" in' \
  '  query) cat "$MIME_STATE" ;;' \
  '  default) printf "%s\\n" "$2" >"$MIME_STATE" ;;' \
  'esac' >"$FIXTURE/fake-bin/xdg-mime"
chmod 755 "$FIXTURE/fake-bin/xdg-mime"
install_local_uri() { "$SETUP" install --register-uri --engine-path /bin/true >/dev/null; }
install_local_uri
assert_eq "$(cat "$MIME_STATE")" itsy-calendar.desktop
assert_file "$XDG_DATA_HOME/applications/itsy-calendar.desktop"
"$SETUP" uninstall >/dev/null
assert_eq "$(cat "$MIME_STATE")" old-calendar.desktop
assert_absent "$XDG_DATA_HOME/applications/itsy-calendar.desktop"
unset MIME_STATE

# URI dispatch accepts only the two documented forms and passes the service
# target/method/value as separate argv entries.  Malformed input is ignored
# without invoking a user-controlled command string.
new_fixture uri-dispatch
rm -- "$FIXTURE/fake-bin/omarchy-shell"
export URI_CALL_LOG=$FIXTURE/uri-call.log
printf '%s\n' \
  '#!/usr/bin/env bash' \
  'printf "%s\\n" "$@" >"$URI_CALL_LOG"' \
  'printf "%s\\n" ok' >"$FIXTURE/fake-bin/omarchy-shell"
chmod 755 "$FIXTURE/fake-bin/omarchy-shell"
"$SETUP" uri itsycal://date/2024-02-29 >/dev/null
assert_eq "$(sed -n '1p' "$URI_CALL_LOG")" io.github.ajanraj.itsy-calendar
assert_eq "$(sed -n '2p' "$URI_CALL_LOG")" date
assert_eq "$(sed -n '3p' "$URI_CALL_LOG")" 2024-02-29
"$SETUP" uri itsycal://date/now >/dev/null
assert_eq "$(sed -n '3p' "$URI_CALL_LOG")" now
"$SETUP" uri itsycal://date/2023-02-29 >/dev/null
assert_eq "$(sed -n '3p' "$URI_CALL_LOG")" now
"$SETUP" uri 'itsycal://date/2024-2-29' >/dev/null
assert_eq "$(sed -n '3p' "$URI_CALL_LOG")" now
"$SETUP" uri 'itsycal://DATE/2024-02-29' >/dev/null
assert_eq "$(sed -n '3p' "$URI_CALL_LOG")" now
unset URI_CALL_LOG

# A Hyprland config error rolls a shortcut change back to the prior fragment.
new_fixture shortcut-failure
install_local
mkdir -p "$FIXTURE/fail-bin"
printf '%s\n' \
  '#!/usr/bin/env bash' \
  'case "${1:-}" in' \
  '  reload) exit 0 ;;' \
  '  configerrors) printf "%s\\n" "parse error" ;;' \
  'esac' >"$FIXTURE/fail-bin/hyprctl"
chmod 755 "$FIXTURE/fail-bin/hyprctl"
old_fragment_hash=$(sha256sum "$XDG_CONFIG_HOME/hypr/itsy-calendar.lua" | awk '{print $1}')
if PATH="$FIXTURE/fail-bin:$FIXTURE/fake-bin:/usr/bin:/bin" "$SETUP" shortcut 'SUPER + CTRL + ALT + E' >"$TEST_ROOT/shortcut-failure.out" 2>"$TEST_ROOT/shortcut-failure.err"; then
  fail 'shortcut update unexpectedly ignored Hyprland config errors'
fi
assert_eq "$(sha256sum "$XDG_CONFIG_HOME/hypr/itsy-calendar.lua" | awk '{print $1}')" "$old_fragment_hash"
assert_eq "$(jq -r '.status' "$XDG_STATE_HOME/itsy-calendar/setup.json")" installed

# Existing user shell JSON is restored byte-for-byte when untouched, including
# a layout with no centerAnchor key.
new_fixture existing
jq 'del(.bar.centerAnchor)' "$FIXTURE/default-shell.json" >"$XDG_CONFIG_HOME/omarchy/shell.json"
before_shell_hash=$(sha256sum "$XDG_CONFIG_HOME/omarchy/shell.json" | awk '{print $1}')
install_local
assert_eq "$(jq -r 'has("bar") and (.bar | has("centerAnchor"))' "$XDG_CONFIG_HOME/omarchy/shell.json")" false
"$SETUP" uninstall >/dev/null
assert_eq "$(sha256sum "$XDG_CONFIG_HOME/omarchy/shell.json" | awk '{print $1}')" "$before_shell_hash"

# Structural shell CAS preserves normal settings, moved entries, and unrelated
# bar edits while disable captures the current plugin entry for re-enable.
new_fixture cas
install_local
jq '
  .bar.layout.center[1].format = "edited by user" |
  .bar.layout.center[1].customSetting = "keep me" |
  .bar.layout.left[0].userMarker = "unrelated edit" |
  .bar.layout.center[1] as $entry |
  .bar.layout.center = (.bar.layout.center | del(.[1])) |
  .bar.layout.right = ([$entry] + .bar.layout.right)
' "$XDG_CONFIG_HOME/omarchy/shell.json" >"$TEST_ROOT/edited.json"
mv -- "$TEST_ROOT/edited.json" "$XDG_CONFIG_HOME/omarchy/shell.json"
"$SETUP" disable >/dev/null
assert_eq "$(jq -r '.bar.layout.right[0].id' "$XDG_CONFIG_HOME/omarchy/shell.json")" omarchy.clock
assert_eq "$(jq -r '.bar.layout.right[0].format' "$XDG_CONFIG_HOME/omarchy/shell.json")" 'dddd HH:mm'
assert_eq "$(jq -r '.bar.layout.left[0].userMarker' "$XDG_CONFIG_HOME/omarchy/shell.json")" 'unrelated edit'
assert_eq "$(jq -r '.shell.disabledEntry.format' "$XDG_STATE_HOME/itsy-calendar/setup.json")" 'edited by user'
install_local
assert_eq "$(jq -r '.bar.layout.right[0].id' "$XDG_CONFIG_HOME/omarchy/shell.json")" io.github.ajanraj.itsy-calendar
assert_eq "$(jq -r '.bar.layout.right[0].customSetting' "$XDG_CONFIG_HOME/omarchy/shell.json")" 'keep me'
assert_eq "$(jq -r '.bar.layout.left[0].userMarker' "$XDG_CONFIG_HOME/omarchy/shell.json")" 'unrelated edit'
"$SETUP" uninstall >/dev/null
assert_eq "$(jq -r '.bar.layout.right[0].id' "$XDG_CONFIG_HOME/omarchy/shell.json")" omarchy.clock
assert_eq "$(jq -r '.bar.layout.right[0].format' "$XDG_CONFIG_HOME/omarchy/shell.json")" 'edited by user'
assert_eq "$(jq -r '.bar.layout.left[0].userMarker' "$XDG_CONFIG_HOME/omarchy/shell.json")" 'unrelated edit'
assert_absent "$XDG_STATE_HOME/itsy-calendar/setup.json"

# An ambiguous duplicate plugin entry is refused without mutation.
new_fixture ambiguous
install_local
jq '.bar.layout.left += [{"id":"io.github.ajanraj.itsy-calendar"}]' "$XDG_CONFIG_HOME/omarchy/shell.json" >"$TEST_ROOT/ambiguous.json"
mv -- "$TEST_ROOT/ambiguous.json" "$XDG_CONFIG_HOME/omarchy/shell.json"
if "$SETUP" disable >"$TEST_ROOT/cas.out" 2>"$TEST_ROOT/cas.err"; then
  fail 'disable unexpectedly accepted an ambiguous shell layout'
fi
grep -Fq 'edited or ambiguous' "$TEST_ROOT/cas.err"
assert_file "$XDG_STATE_HOME/itsy-calendar/setup.json"

# check-update is a machine-readable, non-mutating verb.
new_fixture update
export ITSY_CALENDAR_LATEST_VERSION=0.2.1
update_output=$($SETUP check-update)
assert_eq "$(jq -c . <<<"$update_output")" '{"protocol":1,"ok":true,"data":{"current":"0.2.1","latest":"0.2.1","available":false}}'
assert_eq "$(wc -l <<<"$update_output" | tr -d ' ')" 1

# Remote update checks bound connection time, total time, and response bytes.
new_fixture remote-update
export CURL_ARG_LOG="$FIXTURE/curl-args.log"
export ITSY_CALENDAR_RELEASE_API_URL=https://example.com/releases/latest
printf '%s\n' \
  '#!/usr/bin/env bash' \
  'printf "%s\n" "$@" >"$CURL_ARG_LOG"' \
  'if (( ${FAKE_CURL_STATUS:-0} != 0 )); then exit "$FAKE_CURL_STATUS"; fi' \
  'printf "%s\n" '\''{"tag_name":"v0.2.1"}'\''' >"$FIXTURE/fake-bin/curl"
chmod 755 "$FIXTURE/fake-bin/curl"
update_output=$($SETUP check-update)
assert_eq "$(jq -c . <<<"$update_output")" '{"protocol":1,"ok":true,"data":{"current":"0.2.1","latest":"0.2.1","available":false}}'
assert_adjacent_lines --connect-timeout 10 "$CURL_ARG_LOG"
assert_adjacent_lines --max-time 30 "$CURL_ARG_LOG"
assert_adjacent_lines --max-filesize 65536 "$CURL_ARG_LOG"
assert_adjacent_lines --proto =https "$CURL_ARG_LOG"
assert_adjacent_lines --proto-redir =https "$CURL_ARG_LOG"
export FAKE_CURL_STATUS=63
if update_output=$($SETUP check-update 2>/dev/null); then
  fail 'check-update unexpectedly accepted a downloader size-limit failure'
fi
assert_eq "$(jq -c . <<<"$update_output")" '{"protocol":1,"ok":false,"error":{"code":"update_check_failed","message":"could not query the Itsy Calendar release endpoint","retryable":true}}'

# Curl must reject an oversized engine before checksum verification or install.
new_fixture oversized-engine
oversized_plugin="$TEST_ROOT/oversized-plugin"
mkdir -p "$oversized_plugin/scripts"
cp "$ROOT_DIR/setup" "$oversized_plugin/setup"
cp "$ROOT_DIR/scripts/setup-lib.sh" "$oversized_plugin/scripts/setup-lib.sh"
jq -n '{
  version: "0.2.1",
  "x86_64-unknown-linux-musl": ("0" * 64),
  "aarch64-unknown-linux-musl": ("0" * 64)
}' >"$oversized_plugin/scripts/engine-checksums.json"
export CURL_ARG_LOG="$FIXTURE/curl-args.log"
export REAL_CURL="$SYSTEM_CURL"
printf '%s\n' \
  '#!/usr/bin/env bash' \
  'printf "%s\n" "$@" >"$CURL_ARG_LOG"' \
  'exec "$REAL_CURL" "$@"' >"$FIXTURE/fake-bin/curl"
chmod 755 "$FIXTURE/fake-bin/curl"
oversized_engine="$FIXTURE/oversized-engine"
truncate -s 33554433 "$oversized_engine"
export ITSY_CALENDAR_ENGINE_URL="file://$oversized_engine"
if "$oversized_plugin/setup" install-engine >"$TEST_ROOT/oversized-engine.out" 2>"$TEST_ROOT/oversized-engine.err"; then
  fail 'install-engine unexpectedly accepted an oversized download'
fi
grep -Fq 'could not download Calendar Engine' "$TEST_ROOT/oversized-engine.err"
assert_absent "$XDG_DATA_HOME/itsy-calendar/bin/itsy-calendar-engine"
assert_adjacent_lines --connect-timeout 10 "$CURL_ARG_LOG"
assert_adjacent_lines --max-time 120 "$CURL_ARG_LOG"
assert_adjacent_lines --max-filesize 33554432 "$CURL_ARG_LOG"
assert_adjacent_lines --proto =https,file "$CURL_ARG_LOG"
assert_adjacent_lines --proto-redir =https "$CURL_ARG_LOG"

# If a rollback CAS check encounters a concurrent/missing backup, setup keeps
# an explicit recovery-required journal and the retained transaction backup.
new_fixture incomplete-recovery
install_local
rm -- "$FIXTURE/fake-bin/omarchy-shell"
export READY_FILE="$FIXTURE/restore-ready" GO_FILE="$FIXTURE/restore-go"
printf '%s\n' \
  '#!/usr/bin/env bash' \
  'if [[ ${1:-} == shell && ${2:-} == setPluginEnabled && ${4:-} == false ]]; then' \
  '  : >"$READY_FILE"' \
  '  while [[ ! -e "$GO_FILE" ]]; do sleep 0.01; done' \
  'fi' \
  'exit 0' >"$FIXTURE/fake-bin/omarchy-shell"
chmod 755 "$FIXTURE/fake-bin/omarchy-shell"
ITSY_CALENDAR_FAIL_AFTER=plugin "$SETUP" disable >"$TEST_ROOT/incomplete.out" 2>"$TEST_ROOT/incomplete.err" &
recovery_pid=$!
for _ in $(seq 1 500); do
  [[ -e $READY_FILE ]] && break
  sleep 0.01
done
[[ -e $READY_FILE ]] || fail 'restore failure fixture did not reach plugin boundary'
recovery_backup=$(find "$XDG_STATE_HOME/itsy-calendar/backups" -maxdepth 1 -type d -name 'restore-*' -print -quit)
[[ -n $recovery_backup && -d $recovery_backup ]] || fail 'restore backup was not created'
mv -- "$recovery_backup/shell.before" "$TEST_ROOT/lost-shell.before"
mv -- "$recovery_backup/journal.before" "$TEST_ROOT/lost-journal.before"
: >"$GO_FILE"
set +e
wait "$recovery_pid"
recovery_status=$?
set -e
assert_eq "$recovery_status" 1
assert_eq "$(jq -r '.status' "$XDG_STATE_HOME/itsy-calendar/setup.json")" recovery-required
assert_eq "$(jq -r '.recovery.operation' "$XDG_STATE_HOME/itsy-calendar/setup.json")" disable
assert_eq "$(jq -r '.recovery.backupDir' "$XDG_STATE_HOME/itsy-calendar/setup.json")" "$recovery_backup"
assert_file "$XDG_STATE_HOME/itsy-calendar/setup.json"
[[ -d $recovery_backup ]] || fail 'incomplete rollback backup was not retained'

printf '%s\n' 'setup fixture tests passed'
