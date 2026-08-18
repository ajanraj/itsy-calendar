#!/usr/bin/env bash

set -euo pipefail
IFS=$'\n\t'

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
ROOT_DIR=$(cd -- "$SCRIPT_DIR/../.." && pwd -P)
SETUP="$ROOT_DIR/setup"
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

new_fixture() {
  FIXTURE=$TEST_ROOT/fixture-$1
  mkdir -p "$FIXTURE/config/omarchy" "$FIXTURE/data" "$FIXTURE/state" "$FIXTURE/fake-bin"
  ln -s /bin/true "$FIXTURE/fake-bin/omarchy-shell"
  ln -s /bin/true "$FIXTURE/fake-bin/hyprctl"
  cp /usr/share/omarchy/config/omarchy/shell.json "$FIXTURE/default-shell.json"
  export HOME=$FIXTURE
  export XDG_CONFIG_HOME=$FIXTURE/config
  export XDG_DATA_HOME=$FIXTURE/data
  export XDG_STATE_HOME=$FIXTURE/state
  export ITSY_CALENDAR_DEFAULT_SHELL_CONFIG=$FIXTURE/default-shell.json
  export ITSY_CALENDAR_SKIP_SHELL_IPC=1
  export PATH=$FIXTURE/fake-bin:/usr/bin:/bin
  unset ITSY_CALENDAR_ENGINE_URL ITSY_CALENDAR_ENGINE_SHA256 ITSY_CALENDAR_LATEST_VERSION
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

# Shortcut updates normalize safe chords, reject shell/Lua syntax, and only
# mutate the uniquely owned fragment.
"$SETUP" shortcut 'ctrl + super + d' >/dev/null
grep -Fqx -- 'local key = "SUPER + CTRL + D"' "$XDG_CONFIG_HOME/hypr/itsy-calendar.lua"
assert_eq "$(jq -r '.hypr.shortcut' "$XDG_STATE_HOME/itsy-calendar/setup.json")" 'SUPER + CTRL + D'
shortcut_hash=$(sha256sum "$XDG_CONFIG_HOME/hypr/itsy-calendar.lua" | awk '{print $1}')
if "$SETUP" shortcut 'SUPER + CTRL + ALT + D; rm -rf /' >/dev/null 2>"$TEST_ROOT/shortcut.err"; then
  fail 'shortcut accepted unsafe chord'
fi
if "$SETUP" shortcut 'D' >/dev/null 2>"$TEST_ROOT/shortcut-no-modifier.err"; then
  fail 'shortcut accepted a chord without a modifier'
fi
assert_eq "$(sha256sum "$XDG_CONFIG_HOME/hypr/itsy-calendar.lua" | awk '{print $1}')" "$shortcut_hash"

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
"$SETUP" uninstall >/dev/null
assert_absent "$XDG_CONFIG_HOME/omarchy/shell.json"
assert_absent "$XDG_CONFIG_HOME/hypr/bindings.lua"
assert_absent "$XDG_CONFIG_HOME/hypr/itsy-calendar.lua"
assert_absent "$XDG_DATA_HOME/itsy-calendar/bin/itsy-calendar-engine"
assert_absent "$XDG_STATE_HOME/itsy-calendar/setup.json"
assert_file "$XDG_STATE_HOME/itsy-calendar/runtime.json"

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
export ITSY_CALENDAR_LATEST_VERSION=0.1.0
update_output=$($SETUP check-update)
assert_eq "$(jq -c . <<<"$update_output")" '{"protocol":1,"ok":true,"data":{"current":"0.1.0","latest":"0.1.0","available":false}}'
assert_eq "$(wc -l <<<"$update_output" | tr -d ' ')" 1

printf '%s\n' 'setup fixture tests passed'
