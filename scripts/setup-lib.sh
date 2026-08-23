#!/usr/bin/env bash

# Shared implementation for ./setup.  This file is deliberately a collection
# of shell functions rather than a command-string interpreter: every external
# command is invoked with a fixed argv and all paths are quoted.

set -Eeuo pipefail
IFS=$'\n\t'

SETUP_VERSION=1
PLUGIN_ID="io.github.ajanraj.itsy-calendar"
ENGINE_VERSION=''
ENGINE_BINARY_NAME="itsy-calendar-engine"
STOCK_CLOCK_ID="omarchy.clock"
ENGINE_RELEASE_REPOSITORY="https://github.com/ajanraj/itsy-calendar"
URI_SCHEME="itsycal"
ENGINE_CHECKSUMS_MAP="$SETUP_DIR/scripts/engine-checksums.json"

SETUP_DIR=${SETUP_DIR:?setup directory is required}

home_dir=${HOME:?HOME is required}
xdg_config_home=${XDG_CONFIG_HOME:-"$home_dir/.config"}
xdg_data_home=${XDG_DATA_HOME:-"$home_dir/.local/share"}
xdg_state_home=${XDG_STATE_HOME:-"$home_dir/.local/state"}

state_dir="$xdg_state_home/itsy-calendar"
backup_dir="$state_dir/backups"
journal_path="$state_dir/setup.json"
engine_dir="$xdg_data_home/itsy-calendar/bin"
engine_path="$engine_dir/$ENGINE_BINARY_NAME"
hypr_dir="$xdg_config_home/hypr"
bindings_path="$hypr_dir/bindings.lua"
binding_fragment_path="$hypr_dir/itsy-calendar.lua"
uri_desktop_dir="$xdg_data_home/applications"
uri_desktop_path="$uri_desktop_dir/itsy-calendar.desktop"

shell_config_path=${ITSY_CALENDAR_SHELL_CONFIG:-"$xdg_config_home/omarchy/shell.json"}
omarchy_path=${OMARCHY_PATH:-/usr/share/omarchy}
default_shell_config_path=${ITSY_CALENDAR_DEFAULT_SHELL_CONFIG:-"$omarchy_path/config/omarchy/shell.json"}

binding_begin='-- BEGIN ITSY-CALENDAR SETUP v1 (managed; do not edit)'
binding_end='-- END ITSY-CALENDAR SETUP'
fragment_begin='-- BEGIN ITSY-CALENDAR SETUP v1 (managed; do not edit)'
fragment_end='-- END ITSY-CALENDAR SETUP'

shell_before_section=''
shell_before_index=0
shell_before_entry_json='null'
shell_before_center_anchor_exists=false
shell_before_center_anchor_json='null'
shell_center_anchor_changed=false
shell_installed_entry_json=''
shell_disabled_entry_json=''
shell_user_changed=false

tmp_paths=()
transaction_active=0
rollback_active=0
journal_status=none
snapshot_initializing=0
restore_transaction_active=0
restore_rollback_active=0
restore_snapshot_initializing=0
restore_kind=''
restore_plugin_disabled=0
restore_owned_shell_exists=false
restore_owned_shell_backup=''
restore_owned_shell_mode=600
restore_owned_bindings_exists=false
restore_owned_bindings_backup=''
restore_owned_bindings_mode=600
restore_owned_fragment_exists=false
restore_owned_fragment_backup=''
restore_owned_fragment_mode=600
restore_owned_engine_exists=false
restore_owned_engine_backup=''
restore_owned_engine_mode=600
restore_owned_uri_exists=false
restore_owned_uri_backup=''
restore_owned_uri_mode=600
restore_owned_journal_exists=false
restore_owned_journal_backup=''
restore_owned_journal_mode=600
restore_expected_shell=''
restore_expected_bindings=''
restore_expected_fragment=''
restore_expected_engine=''
restore_expected_uri_desktop=''
restore_expected_uri_default=''
restore_expected_uri_set=0
restore_expected_journal=''
restore_before_uri_default=''
restore_backup_dir=''
restore_original_journal_status=''
journal_recovery_dir=''
restore_live_shell_dirty=0
restore_live_hypr_dirty=0
restore_live_plugin_disabled=0
shortcut_transaction_active=0
shortcut_rollback_active=0
shortcut_old_chord=''
shortcut_old_hash=''
shortcut_new_hash=''
main_bash_pid=$BASHPID

cleanup_setup_temps() {
  local path
  for path in "${tmp_paths[@]:-}"; do
    [[ -n $path ]] && rm -f -- "$path"
  done
  return 0
}
trap cleanup_setup_temps EXIT

log() {
  printf '%s\n' "$*"
}

warn() {
  printf 'setup: warning: %s\n' "$*" >&2
}

die() {
  printf 'setup: error: %s\n' "$*" >&2
  return 1
}

require_command() {
  local command_name=$1
  command -v "$command_name" >/dev/null 2>&1 || die "required command not found: $command_name"
}

require_setup_prerequisites() {
  require_command jq
  load_engine_version
  require_command sha256sum
  if [[ ${register_uri_requested:-false} == true ]]; then
    require_command xdg-mime
  fi
  if [[ -z ${engine_local_path:-} && ! -f $engine_path ]] && ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
    die "curl or wget is required for a release engine download"
  fi
}

load_engine_version() {
  is_regular_file "$ENGINE_CHECKSUMS_MAP" || die "pinned engine checksum map is missing: $ENGINE_CHECKSUMS_MAP"
  ENGINE_VERSION=$(jq -r '.version // empty' "$ENGINE_CHECKSUMS_MAP")
  version_is_valid "$ENGINE_VERSION" || die "pinned engine checksum map has an invalid version"
}

is_regular_file() {
  [[ -f $1 && ! -L $1 ]]
}

sha256_file() {
  local path=$1
  is_regular_file "$path" || return 1
  sha256sum -- "$path" | awk '{print $1}'
}

sha256_is_valid() {
  [[ $1 =~ ^[0-9a-fA-F]{64}$ ]]
}

mkdir_private() {
  local path=$1
  mkdir -p -- "$path"
  chmod 700 -- "$path"
}

make_temp_in() {
  local dir=$1
  mkdir -p -- "$dir"
  local path
  path=$(mktemp "$dir/.itsy-calendar.XXXXXX")
  tmp_paths+=("$path")
  printf '%s\n' "$path"
}

atomic_copy() {
  local source=$1 target=$2 mode=${3:-}
  local target_dir temp
  target_dir=$(dirname -- "$target")
  mkdir -p -- "$target_dir"
  temp=$(make_temp_in "$target_dir")
  cp -- "$source" "$temp"
  if [[ -n $mode ]]; then
    chmod "$mode" -- "$temp"
  elif [[ -e $target ]]; then
    chmod --reference="$target" -- "$temp"
  else
    chmod 600 -- "$temp"
  fi
  mv -f -- "$temp" "$target"
}

atomic_write_text() {
  local target=$1 mode=$2
  local target_dir temp
  target_dir=$(dirname -- "$target")
  mkdir -p -- "$target_dir"
  temp=$(make_temp_in "$target_dir")
  cat >"$temp"
  chmod "$mode" -- "$temp"
  mv -f -- "$temp" "$target"
}

atomic_write_from_file() {
  local source=$1 target=$2 mode=${3:-}
  local target_dir temp
  target_dir=$(dirname -- "$target")
  mkdir -p -- "$target_dir"
  temp=$(make_temp_in "$target_dir")
  cp -- "$source" "$temp"
  if [[ -n $mode ]]; then
    chmod "$mode" -- "$temp"
  elif [[ -e $target ]]; then
    chmod --reference="$target" -- "$temp"
  else
    chmod 600 -- "$temp"
  fi
  mv -f -- "$temp" "$target"
}

remove_regular_file() {
  local path=$1
  if [[ -L $path ]]; then
    die "refusing to remove symlink: $path"
  fi
  [[ ! -e $path ]] || rm -f -- "$path"
}

snapshot_file() {
  # Sets SNAP_* globals.  Backups are outside the checkout and are immutable
  # inputs to later compare-and-swap restoration.
  local path=$1 backup=$2
  SNAP_EXISTS=false
  SNAP_HASH=''
  SNAP_MODE='600'
  SNAP_BACKUP=''
  if [[ -L $path ]]; then
    die "refusing to manage symlink: $path"
  fi
  if [[ -e $path ]]; then
    is_regular_file "$path" || die "expected a regular file: $path"
    SNAP_EXISTS=true
    SNAP_HASH=$(sha256_file "$path")
    SNAP_MODE=$(stat -c '%a' -- "$path")
    cp -- "$path" "$backup"
    chmod 600 -- "$backup"
    SNAP_BACKUP=$backup
  fi
}

current_hash_or_absent() {
  local path=$1
  if [[ -L $path ]]; then
    printf '%s\n' 'SYMLINK'
  elif [[ -e $path ]]; then
    sha256_file "$path"
  else
    printf '%s\n' 'ABSENT'
  fi
}

restore_snapshot_cas() {
  # Restore a snapshot only when the current bytes match our owned hash.
  local path=$1 expected=$2 before_exists=$3 before_backup=$4 before_mode=$5
  local current
  current=$(current_hash_or_absent "$path")
  if [[ $current != "$expected" ]]; then
    die "refusing to restore edited state: $path (expected $expected, found $current)"
    return 1
  fi
  if [[ $before_exists == true ]]; then
    if ! is_regular_file "$before_backup"; then
      die "missing journal backup: $before_backup"
      return 1
    fi
    atomic_copy "$before_backup" "$path" "$before_mode" || return 1
  else
    remove_regular_file "$path" || return 1
  fi
}

restore_snapshot_unchecked() {
  local path=$1 before_exists=$2 before_backup=$3 before_mode=$4
  if [[ $before_exists == true ]]; then
    if ! is_regular_file "$before_backup"; then
      die "missing journal backup: $before_backup"
      return 1
    fi
    atomic_copy "$before_backup" "$path" "$before_mode" || return 1
  else
    remove_regular_file "$path" || return 1
  fi
}

validate_abs_path() {
  local path=$1 expected=$2 label=$3
  [[ $path == "$expected" ]] || die "journal $label path does not match this installation"
}

valid_bool() {
  [[ $1 == true || $1 == false ]]
}

json_null_or_path() {
  if [[ -n $1 ]]; then
    jq -cn --arg value "$1" '$value'
  else
    printf '%s\n' null
  fi
}

write_journal() {
  local status=$1
  local temp
  mkdir_private "$state_dir"
  mkdir -p -- "$backup_dir"
  temp=$(make_temp_in "$state_dir")
  jq -n \
    --arg status "$status" \
    --arg plugin "$PLUGIN_ID" \
    --arg shell_path "$shell_config_path" \
    --arg shell_before_hash "$shell_before_hash" \
    --arg shell_owned_hash "$shell_owned_hash" \
    --arg shell_before_backup "$shell_before_backup" \
    --arg shell_before_mode "$shell_before_mode" \
    --argjson shell_before_exists "$shell_before_exists" \
    --arg shell_before_section "$shell_before_section" \
    --argjson shell_before_index "$shell_before_index" \
    --arg shell_before_entry "$shell_before_entry_json" \
    --argjson shell_before_center_anchor_exists "$shell_before_center_anchor_exists" \
    --arg shell_before_center_anchor "$shell_before_center_anchor_json" \
    --argjson shell_center_anchor_changed "$shell_center_anchor_changed" \
    --arg shell_installed_entry "$shell_installed_entry_json" \
    --arg shell_disabled_entry "$shell_disabled_entry_json" \
    --argjson shell_user_changed "$shell_user_changed" \
    --arg bindings_path "$bindings_path" \
    --arg bindings_before_hash "$bindings_before_hash" \
    --arg bindings_owned_hash "$bindings_owned_hash" \
    --arg bindings_before_backup "$bindings_before_backup" \
    --arg bindings_before_mode "$bindings_before_mode" \
    --argjson bindings_before_exists "$bindings_before_exists" \
    --arg fragment_path "$binding_fragment_path" \
    --arg fragment_before_hash "$fragment_before_hash" \
    --arg fragment_owned_hash "$fragment_owned_hash" \
    --arg fragment_before_backup "$fragment_before_backup" \
    --arg fragment_before_mode "$fragment_before_mode" \
    --argjson fragment_before_exists "$fragment_before_exists" \
    --arg shortcut "$binding_chord" \
    --arg engine_path "$engine_path" \
    --arg engine_before_hash "$engine_before_hash" \
    --arg engine_owned_hash "$engine_owned_hash" \
    --arg engine_before_backup "$engine_before_backup" \
    --arg engine_before_mode "$engine_before_mode" \
    --argjson engine_before_exists "$engine_before_exists" \
    --argjson uri_enabled "$uri_enabled" \
    --arg uri_desktop_path "$uri_desktop_path" \
    --arg uri_before_default "$uri_before_default" \
    --arg uri_owned_default "itsy-calendar.desktop" \
    --arg uri_desktop_before_hash "$uri_desktop_before_hash" \
    --arg uri_desktop_owned_hash "$uri_desktop_owned_hash" \
    --arg uri_desktop_before_backup "$uri_desktop_before_backup" \
    --arg uri_desktop_before_mode "$uri_desktop_before_mode" \
    --argjson uri_desktop_before_exists "$uri_desktop_before_exists" \
    --arg restore_kind "$restore_kind" \
    --arg restore_backup_dir "$restore_backup_dir" \
    '{
      version: 1,
      pluginId: $plugin,
      status: $status,
      shell: {
        path: $shell_path,
        before: {exists: $shell_before_exists, sha256: $shell_before_hash, backup: $shell_before_backup, mode: $shell_before_mode},
        beforeLayout: {
          section: $shell_before_section,
          index: $shell_before_index,
          entry: ($shell_before_entry | fromjson),
          centerAnchor: {exists: $shell_before_center_anchor_exists, changed: $shell_center_anchor_changed, value: ($shell_before_center_anchor | fromjson)}
        },
        installedEntry: (if $shell_installed_entry == "" then null else ($shell_installed_entry | fromjson) end),
        disabledEntry: (if $shell_disabled_entry == "" then null else ($shell_disabled_entry | fromjson) end),
        userChanged: $shell_user_changed,
        ownedSha256: $shell_owned_hash
      },
      hypr: {
        shortcut: $shortcut,
        bindings: {
          path: $bindings_path,
          before: {exists: $bindings_before_exists, sha256: $bindings_before_hash, backup: $bindings_before_backup, mode: $bindings_before_mode},
          ownedSha256: $bindings_owned_hash
        },
        fragment: {
          path: $fragment_path,
          before: {exists: $fragment_before_exists, sha256: $fragment_before_hash, backup: $fragment_before_backup, mode: $fragment_before_mode},
          ownedSha256: $fragment_owned_hash
        }
      },
      engine: {
        path: $engine_path,
        before: {exists: $engine_before_exists, sha256: $engine_before_hash, backup: $engine_before_backup, mode: $engine_before_mode},
        ownedSha256: $engine_owned_hash
      },
      uri: {
        enabled: $uri_enabled,
        scheme: "itsycal",
        desktopPath: $uri_desktop_path,
        beforeDefault: $uri_before_default,
        ownedDefault: $uri_owned_default,
        desktop: {before: {exists: $uri_desktop_before_exists, sha256: $uri_desktop_before_hash, backup: $uri_desktop_before_backup, mode: $uri_desktop_before_mode}, ownedSha256: $uri_desktop_owned_hash}
      },
      recovery: (if $status == "recovery-required" then {operation: $restore_kind, backupDir: $restore_backup_dir} else null end)
    }' >"$temp"
  chmod 600 -- "$temp"
  mv -f -- "$temp" "$journal_path"
}

empty_snapshot_globals() {
  local prefix=$1
  printf -v "${prefix}_exists" '%s' false
  printf -v "${prefix}_hash" '%s' ''
  printf -v "${prefix}_backup" '%s' ''
  printf -v "${prefix}_mode" '%s' 600
}

load_journal() {
  [[ -f $journal_path ]] || return 1
  require_command jq
  jq -e '.version == 1 and .pluginId == $plugin' --arg plugin "$PLUGIN_ID" "$journal_path" >/dev/null ||
    die "invalid or foreign setup journal: $journal_path"

  journal_status=$(jq -r '.status // empty' "$journal_path")
  [[ $journal_status == installed || $journal_status == disabled || $journal_status == engine-only || $journal_status == installing || $journal_status == recovery-required ]] ||
    die "unknown setup journal status: $journal_status"

  journal_shell_path=$(jq -r '.shell.path // empty' "$journal_path")
  journal_bindings_path=$(jq -r '.hypr.bindings.path // empty' "$journal_path")
  journal_fragment_path=$(jq -r '.hypr.fragment.path // empty' "$journal_path")
  journal_engine_path=$(jq -r '.engine.path // empty' "$journal_path")
  validate_abs_path "$journal_shell_path" "$shell_config_path" shell
  validate_abs_path "$journal_bindings_path" "$bindings_path" bindings
  validate_abs_path "$journal_fragment_path" "$binding_fragment_path" fragment
  validate_abs_path "$journal_engine_path" "$engine_path" engine

  shell_before_exists=$(jq -r '.shell.before.exists' "$journal_path")
  shell_before_hash=$(jq -r '.shell.before.sha256 // empty' "$journal_path")
  shell_before_backup=$(jq -r '.shell.before.backup // empty' "$journal_path")
  shell_before_mode=$(jq -r '.shell.before.mode // "600"' "$journal_path")
  shell_before_section=$(jq -r '.shell.beforeLayout.section // empty' "$journal_path")
  shell_before_index=$(jq -r '.shell.beforeLayout.index // empty' "$journal_path")
  shell_before_entry_json=$(jq -c '.shell.beforeLayout.entry // empty' "$journal_path")
  shell_before_center_anchor_exists=$(jq -r '.shell.beforeLayout.centerAnchor.exists // false' "$journal_path")
  shell_before_center_anchor_json=$(jq -c \
    'if (.shell.beforeLayout.centerAnchor | type == "object" and has("value")) then .shell.beforeLayout.centerAnchor.value else null end' \
    "$journal_path")
  shell_center_anchor_changed=$(jq -r \
    '(.shell.beforeLayout.centerAnchor.changed // ((.shell.beforeLayout.centerAnchor.exists == true) and (.shell.beforeLayout.centerAnchor.value == "omarchy.clock")))' \
    "$journal_path")
  shell_installed_entry_json=$(jq -c '.shell.installedEntry // empty' "$journal_path")
  shell_disabled_entry_json=$(jq -c '.shell.disabledEntry // empty' "$journal_path")
  shell_user_changed=$(jq -r '.shell.userChanged // false' "$journal_path")
  shell_owned_hash=$(jq -r '.shell.ownedSha256 // empty' "$journal_path")
  bindings_before_exists=$(jq -r '.hypr.bindings.before.exists' "$journal_path")
  bindings_before_hash=$(jq -r '.hypr.bindings.before.sha256 // empty' "$journal_path")
  bindings_before_backup=$(jq -r '.hypr.bindings.before.backup // empty' "$journal_path")
  bindings_before_mode=$(jq -r '.hypr.bindings.before.mode // "600"' "$journal_path")
  bindings_owned_hash=$(jq -r '.hypr.bindings.ownedSha256 // empty' "$journal_path")
  fragment_before_exists=$(jq -r '.hypr.fragment.before.exists' "$journal_path")
  fragment_before_hash=$(jq -r '.hypr.fragment.before.sha256 // empty' "$journal_path")
  fragment_before_backup=$(jq -r '.hypr.fragment.before.backup // empty' "$journal_path")
  fragment_before_mode=$(jq -r '.hypr.fragment.before.mode // "600"' "$journal_path")
  fragment_owned_hash=$(jq -r '.hypr.fragment.ownedSha256 // empty' "$journal_path")
  binding_chord=$(jq -r '.hypr.shortcut // "SUPER + CTRL + ALT + D"' "$journal_path")
  validate_shortcut_chord "$binding_chord"
  binding_chord=$SHORTCUT_NORMALIZED
  engine_before_exists=$(jq -r '.engine.before.exists' "$journal_path")
  engine_before_hash=$(jq -r '.engine.before.sha256 // empty' "$journal_path")
  engine_before_backup=$(jq -r '.engine.before.backup // empty' "$journal_path")
  engine_before_mode=$(jq -r '.engine.before.mode // "600"' "$journal_path")
  engine_owned_hash=$(jq -r '.engine.ownedSha256 // empty' "$journal_path")
  uri_enabled=$(jq -r '.uri.enabled // false' "$journal_path")
  uri_before_default=$(jq -r '.uri.beforeDefault // empty' "$journal_path")
  uri_desktop_before_exists=$(jq -r '.uri.desktop.before.exists // false' "$journal_path")
  uri_desktop_before_hash=$(jq -r '.uri.desktop.before.sha256 // empty' "$journal_path")
  uri_desktop_before_backup=$(jq -r '.uri.desktop.before.backup // empty' "$journal_path")
  uri_desktop_before_mode=$(jq -r '.uri.desktop.before.mode // "600"' "$journal_path")
  uri_desktop_owned_hash=$(jq -r '.uri.desktop.ownedSha256 // empty' "$journal_path")
  journal_recovery_dir=$(jq -r '.recovery.backupDir // empty' "$journal_path")

  for value in "$shell_before_exists" "$bindings_before_exists" "$fragment_before_exists" "$engine_before_exists" "$uri_enabled" "$uri_desktop_before_exists" "$shell_user_changed" "$shell_center_anchor_changed"; do
    valid_bool "$value" || die "invalid boolean in setup journal"
  done
  valid_bool "$shell_before_center_anchor_exists" || die "invalid centerAnchor boolean in setup journal"
  [[ -n $shell_before_section && $shell_before_index =~ ^[0-9]+$ ]] ||
    die "missing shell layout metadata in setup journal"
  jq -e 'type == "object" and .id == "omarchy.clock"' <<<"$shell_before_entry_json" >/dev/null ||
    die "invalid stock clock entry in setup journal"
  if [[ -n $shell_disabled_entry_json ]]; then
    jq -e --arg plugin "$PLUGIN_ID" 'type == "object" and .id == $plugin' <<<"$shell_disabled_entry_json" >/dev/null ||
      die "invalid disabled Itsy Calendar entry in setup journal"
  fi
  if [[ -n $shell_installed_entry_json ]]; then
    jq -e --arg plugin "$PLUGIN_ID" 'type == "object" and .id == $plugin' <<<"$shell_installed_entry_json" >/dev/null ||
      die "invalid installed Itsy Calendar entry in setup journal"
  fi
  for backup in "$shell_before_backup" "$bindings_before_backup" "$fragment_before_backup" "$engine_before_backup" "$uri_desktop_before_backup"; do
    [[ -z $backup || $backup == "$backup_dir/"* ]] || die "journal backup is outside the setup state directory"
  done
  [[ -z $shell_before_backup || -f $shell_before_backup ]] || die "missing shell journal backup"
  [[ -z $bindings_before_backup || -f $bindings_before_backup ]] || die "missing bindings journal backup"
  [[ -z $fragment_before_backup || -f $fragment_before_backup ]] || die "missing fragment journal backup"
  [[ -z $engine_before_backup || -f $engine_before_backup ]] || die "missing engine journal backup"
  [[ -z $uri_desktop_before_backup || -f $uri_desktop_before_backup ]] || die "missing URI journal backup"
  if [[ $journal_status == recovery-required ]]; then
    [[ -n $journal_recovery_dir && $journal_recovery_dir == "$backup_dir/"* && -d $journal_recovery_dir ]] ||
      die "recovery journal is missing its retained rollback backup"
  fi
}

setup_source_file() {
  if [[ -L $shell_config_path ]]; then
    die "refusing to manage symlink: $shell_config_path"
  elif [[ -f $shell_config_path ]]; then
    printf '%s\n' "$shell_config_path"
  else
    is_regular_file "$default_shell_config_path" || die "Omarchy shell defaults not found: $default_shell_config_path"
    printf '%s\n' "$default_shell_config_path"
  fi
}

validate_shell_config() {
  local source=$1
  require_command jq
  jq -e '
    (.bar | type == "object") and
    (.bar.layout | type == "object") and
    (.bar.layout as $layout | all(["left", "center", "right"][]; ($layout[.] | type) == "array"))
  ' "$source" >/dev/null || die "Omarchy shell config has no usable bar layout: $source"
}

capture_shell_before_layout() {
  local source=$1 stock_count plugin_count section index
  validate_shell_config "$source"
  stock_count=$(clock_count "$source" "$STOCK_CLOCK_ID")
  plugin_count=$(clock_count "$source" "$PLUGIN_ID")
  [[ $stock_count == 1 && $plugin_count == 0 ]] ||
    die "expected exactly one $STOCK_CLOCK_ID entry and no Itsy Calendar entry"

  section=''
  index=''
  while IFS=$'\t' read -r section index; do
    [[ -n $section && -n $index ]] && break
  done < <(shell_layout_location "$source" "$STOCK_CLOCK_ID")
  [[ -n $section && $index =~ ^[0-9]+$ ]] || die "could not locate the stock clock entry"
  shell_before_section=$section
  shell_before_index=$index
  shell_before_entry_json=$(jq -c --arg section "$section" --argjson index "$index" \
    '.bar.layout[$section][$index]' "$source")
  shell_before_center_anchor_exists=$(jq -r \
    '(.bar | type == "object" and has("centerAnchor"))' "$source")
  shell_before_center_anchor_json=$(jq -c \
    'if (.bar | type == "object" and has("centerAnchor")) then .bar.centerAnchor else null end' "$source")
  shell_center_anchor_changed=false
  if [[ $shell_before_center_anchor_exists == true && $shell_before_center_anchor_json == "\"$STOCK_CLOCK_ID\"" ]]; then
    shell_center_anchor_changed=true
  fi
}

shell_plugin_entry_json() {
  local source=$1
  jq -c --arg plugin "$PLUGIN_ID" '
    [.bar.layout.left[], .bar.layout.center[], .bar.layout.right[]]
    | map(select(type == "object" and .id == $plugin))
    | if length == 1 then .[0] else empty end
  ' "$source"
}

shell_layout_location() {
  local source=$1 id=$2
  jq -r --arg id "$id" '
    ["left", "center", "right"][] as $section
    | .bar.layout[$section] | to_entries[]
    | select(.value | type == "object" and .id == $id)
    | [$section, (.key | tostring)] | @tsv
  ' "$source"
}

shell_layout_is_plugin_owned() {
  local source=$1 stock_count plugin_count
  validate_shell_config "$source"
  stock_count=$(clock_count "$source" "$STOCK_CLOCK_ID")
  plugin_count=$(clock_count "$source" "$PLUGIN_ID")
  [[ $stock_count == 0 && $plugin_count == 1 ]]
}

shell_layout_is_stock_owned() {
  local source=$1 stock_count plugin_count
  validate_shell_config "$source"
  stock_count=$(clock_count "$source" "$STOCK_CLOCK_ID")
  plugin_count=$(clock_count "$source" "$PLUGIN_ID")
  [[ $stock_count == 1 && $plugin_count == 0 ]]
}

clock_count() {
  local source=$1 id=$2
  jq -r --arg id "$id" '
    [.bar.layout.left[], .bar.layout.center[], .bar.layout.right[]]
    | map(select(type == "object" and .id == $id))
    | length
  ' "$source"
}

replace_clock_atomically() {
  local source=$1 target=$2
  local temp mode
  validate_shell_config "$source"
  local stock_count plugin_count
  stock_count=$(clock_count "$source" "$STOCK_CLOCK_ID")
  plugin_count=$(clock_count "$source" "$PLUGIN_ID")
  if [[ $stock_count != 1 ]]; then
    if [[ $stock_count == 0 && $plugin_count == 1 ]]; then
      die "Itsy Calendar is already in the shell layout; use doctor to inspect ownership"
    fi
    die "expected exactly one $STOCK_CLOCK_ID entry, found $stock_count"
  fi
  [[ $plugin_count == 0 ]] || die "shell layout already contains the Itsy Calendar entry"

  temp=$(make_temp_in "$(dirname -- "$target")")
  jq -e --arg stock "$STOCK_CLOCK_ID" --arg replacement "$PLUGIN_ID" '
    def is_stock: type == "object" and .id == $stock;
    reduce ["left", "center", "right"][] as $section (.;
      .bar.layout[$section] |= map(if is_stock then .id = $replacement else . end)
    )
    | if (.bar.centerAnchor? == $stock) then .bar.centerAnchor = $replacement else . end
  ' "$source" >"$temp" || die "could not update Omarchy shell config"
  if [[ -e $target ]]; then
    mode=$(stat -c '%a' -- "$target")
  else
    mode=600
  fi
  chmod "$mode" -- "$temp"
  mv -f -- "$temp" "$target"
}

restore_stock_structurally() {
  local source=$1 target=$2 temp mode section index
  shell_layout_is_plugin_owned "$source" ||
    die "cannot restore stock clock from ambiguous current layout"
  while IFS=$'\t' read -r section index; do
    [[ -n $section && -n $index ]] && break
  done < <(shell_layout_location "$source" "$PLUGIN_ID")
  [[ -n $section && $index =~ ^[0-9]+$ ]] || die "could not locate the Itsy Calendar entry"
  shell_disabled_entry_json=$(shell_plugin_entry_json "$source")
  jq -e --arg plugin "$PLUGIN_ID" --arg stock "$STOCK_CLOCK_ID" \
    'type == "object" and .id == $plugin' <<<"$shell_disabled_entry_json" >/dev/null ||
    die "could not preserve the Itsy Calendar settings"

  temp=$(make_temp_in "$(dirname -- "$target")")
  jq -e \
    --arg section "$section" \
    --argjson index "$index" \
    --argjson stock_entry "$shell_before_entry_json" \
    --arg plugin "$PLUGIN_ID" \
    --argjson before_anchor_exists "$shell_before_center_anchor_exists" \
    --argjson restore_anchor "$shell_center_anchor_changed" \
    --argjson before_anchor "$shell_before_center_anchor_json" '
      .bar.layout[$section][$index] = $stock_entry
      | if $restore_anchor and (.bar.centerAnchor? == $plugin) then
          if $before_anchor_exists then .bar.centerAnchor = $before_anchor
          else del(.bar.centerAnchor)
          end
        else .
        end
    ' "$source" >"$temp" || die "could not restore stock Omarchy clock"
  if [[ -e $target ]]; then mode=$(stat -c '%a' -- "$target"); else mode=600; fi
  chmod "$mode" -- "$temp"
  mv -f -- "$temp" "$target"
}

restore_disabled_entry_structurally() {
  local source=$1 target=$2 temp mode section index
  [[ -n $shell_disabled_entry_json ]] || {
    replace_clock_atomically "$source" "$target"
    return 0
  }
  shell_layout_is_stock_owned "$source" ||
    die "cannot re-enable from ambiguous disabled shell layout"
  while IFS=$'\t' read -r section index; do
    [[ -n $section && -n $index ]] && break
  done < <(shell_layout_location "$source" "$STOCK_CLOCK_ID")
  [[ -n $section && $index =~ ^[0-9]+$ ]] || die "could not locate the stock clock entry"
  temp=$(make_temp_in "$(dirname -- "$target")")
  jq -e \
    --arg section "$section" \
    --argjson index "$index" \
    --argjson plugin_entry "$shell_disabled_entry_json" \
    --arg stock "$STOCK_CLOCK_ID" \
    --arg plugin "$PLUGIN_ID" \
    --argjson restore_anchor "$shell_center_anchor_changed" '
      .bar.layout[$section][$index] = ($plugin_entry | .id = $plugin)
      | if $restore_anchor and (.bar.centerAnchor? == $stock) then .bar.centerAnchor = $plugin else . end
    ' "$source" >"$temp" || die "could not restore the disabled Itsy Calendar entry"
  if [[ -e $target ]]; then mode=$(stat -c '%a' -- "$target"); else mode=600; fi
  chmod "$mode" -- "$temp"
  mv -f -- "$temp" "$target"
}

uninstall_shell_structurally() {
  local source=$1 target=$2 temp mode section index current_entry
  shell_layout_is_plugin_owned "$source" ||
    die "cannot uninstall from ambiguous current shell layout"

  # A byte-identical entry and file can be restored exactly.  Once unrelated
  # settings or widgets changed, only the setup-owned id/anchor edits are
  # reversed and all other current content is retained.
  if [[ $shell_before_exists == true && -n $shell_owned_hash &&
        $(current_hash_or_absent "$source") == "$shell_owned_hash" ]]; then
    restore_snapshot_cas "$source" "$shell_owned_hash" true "$shell_before_backup" "$shell_before_mode"
    return 0
  fi
  if [[ $shell_before_exists == false && $shell_user_changed == false && -n $shell_owned_hash &&
        $(current_hash_or_absent "$source") == "$shell_owned_hash" ]]; then
    remove_regular_file "$target"
    return 0
  fi

  while IFS=$'\t' read -r section index; do
    [[ -n $section && -n $index ]] && break
  done < <(shell_layout_location "$source" "$PLUGIN_ID")
  [[ -n $section && $index =~ ^[0-9]+$ ]] || die "could not locate the Itsy Calendar entry"
  current_entry=$(shell_plugin_entry_json "$source")
  [[ -n $current_entry ]] || die "could not inspect the Itsy Calendar entry"
  temp=$(make_temp_in "$(dirname -- "$target")")
  jq -e \
    --arg section "$section" \
    --argjson index "$index" \
    --arg stock "$STOCK_CLOCK_ID" \
    --arg plugin "$PLUGIN_ID" \
    --argjson before_anchor_exists "$shell_before_center_anchor_exists" \
    --argjson restore_anchor "$shell_center_anchor_changed" \
    --argjson before_anchor "$shell_before_center_anchor_json" '
      .bar.layout[$section][$index].id = $stock
      | if $restore_anchor and (.bar.centerAnchor? == $plugin) then
          if $before_anchor_exists then .bar.centerAnchor = $before_anchor
          else del(.bar.centerAnchor)
          end
        else .
        end
    ' "$source" >"$temp" || die "could not remove the Itsy Calendar shell entry"
  if [[ -e $target ]]; then mode=$(stat -c '%a' -- "$target"); else mode=600; fi
  chmod "$mode" -- "$temp"
  mv -f -- "$temp" "$target"
}

uninstall_disabled_shell_structurally() {
  local source=$1
  [[ -f $source ]] || return 0
  shell_layout_is_stock_owned "$source" ||
    die "cannot uninstall from ambiguous disabled shell layout"
  # The disabled state is already stock.  Remove/restore the setup-created
  # shell file only when it is unchanged; otherwise preserve user edits.
  if [[ -n $shell_owned_hash && $(current_hash_or_absent "$source") == "$shell_owned_hash" ]]; then
    if [[ $shell_before_exists == true ]]; then
      restore_snapshot_cas "$source" "$shell_owned_hash" true "$shell_before_backup" "$shell_before_mode"
    else
      remove_regular_file "$source"
    fi
  fi
}

validate_shortcut_chord() {
  local raw=$1 token normalized key='' part
  local super_seen=false ctrl_seen=false alt_seen=false shift_seen=false
  local -a parts
  [[ -n $raw && $raw != *$'\n'* && $raw != *$'\r'* && $raw != *'"'* && $raw != *"'"* &&
    $raw != *'\\'* && $raw != *';'* && $raw != *'`'* ]] ||
    die "shortcut must be one safe Hyprland chord"
  local old_ifs=$IFS
  IFS='+' read -r -a parts <<<"$raw"
  IFS=$old_ifs
  (( ${#parts[@]} >= 2 && ${#parts[@]} <= 5 )) ||
    die "shortcut must contain modifiers and exactly one key"
  for part in "${parts[@]}"; do
    token=$part
    while [[ $token == [[:space:]]* ]]; do token=${token:1}; done
    while [[ $token == *[[:space:]] ]]; do token=${token:0:${#token}-1}; done
    normalized=${token^^}
    case $normalized in
      SUPER)
        [[ $super_seen == false ]] || die "shortcut repeats SUPER"
        super_seen=true
        ;;
      CTRL)
        [[ $ctrl_seen == false ]] || die "shortcut repeats CTRL"
        ctrl_seen=true
        ;;
      ALT)
        [[ $alt_seen == false ]] || die "shortcut repeats ALT"
        alt_seen=true
        ;;
      SHIFT)
        [[ $shift_seen == false ]] || die "shortcut repeats SHIFT"
        shift_seen=true
        ;;
      *)
        [[ $normalized =~ ^([A-Z0-9]|F([1-9]|1[0-2]))$ ]] ||
          die "shortcut contains an unsafe key token"
        [[ -z $key ]] || die "shortcut must contain exactly one key"
        key=$normalized
        ;;
    esac
  done
  [[ -n $key ]] || die "shortcut must contain exactly one key"
  [[ $super_seen == true || $ctrl_seen == true || $alt_seen == true || $shift_seen == true ]] ||
    die "shortcut must contain at least one modifier"
  local result=''
  [[ $super_seen == true ]] && result+='SUPER + '
  [[ $ctrl_seen == true ]] && result+='CTRL + '
  [[ $alt_seen == true ]] && result+='ALT + '
  [[ $shift_seen == true ]] && result+='SHIFT + '
  SHORTCUT_NORMALIZED="${result}${key}"
}

validate_shortcut_chord "SUPER + CTRL + ALT + D"
binding_chord=$SHORTCUT_NORMALIZED

plugin_binding_text() {
  local key=${binding_chord:-SUPER + CTRL + ALT + D}
  cat <<LUA
-- BEGIN ITSY-CALENDAR SETUP v1 (managed; do not edit)
-- The stock Omarchy calendar binding is replaced only in this fragment.
local key = "$key"
hl.unbind(key)
o.bind(key, "Calendar", "omarchy-shell shell toggle io.github.ajanraj.itsy-calendar")
-- END ITSY-CALENDAR SETUP
LUA
}

binding_include_text() {
  cat <<'LUA'
-- BEGIN ITSY-CALENDAR SETUP v1 (managed; do not edit)
require("hypr.itsy-calendar")
-- END ITSY-CALENDAR SETUP
LUA
}

contains_complete_marker_pair() {
  local path=$1 begin=$2 end=$3
  grep -Fqx -- "$begin" "$path" && grep -Fqx -- "$end" "$path"
}

prepare_hypr_changes() {
  local binding_temp fragment_temp
  if [[ -L $bindings_path || -L $binding_fragment_path ]]; then
    die "refusing to manage symlinked Hyprland configuration"
  fi
  if [[ -e $binding_fragment_path ]]; then
    is_regular_file "$binding_fragment_path" || die "expected a regular Hyprland fragment: $binding_fragment_path"
    if contains_complete_marker_pair "$binding_fragment_path" "$fragment_begin" "$fragment_end"; then
      die "an Itsy Calendar Hypr fragment exists without a matching setup journal"
    else
      die "Hyprland fragment path is already occupied: $binding_fragment_path"
    fi
  fi
  if [[ -f $bindings_path ]]; then
    if grep -Fqx -- "$binding_begin" "$bindings_path" || grep -Fqx -- "$binding_end" "$bindings_path"; then
      die "an Itsy Calendar binding include exists without a matching setup journal"
    elif grep -Eq 'o\.bind\("SUPER[[:space:]]*\+[[:space:]]*CTRL[[:space:]]*\+[[:space:]]*ALT[[:space:]]*\+[[:space:]]*D"' "$bindings_path"; then
      die "user bindings already define Super+Ctrl+Alt+D; refusing ambiguous ownership"
    fi
  fi

  mkdir -p -- "$hypr_dir"
  if [[ -e $binding_fragment_path ]]; then
    fragment_temp=$(make_temp_in "$hypr_dir")
    plugin_binding_text >"$fragment_temp"
    chmod --reference="$binding_fragment_path" -- "$fragment_temp"
    mv -f -- "$fragment_temp" "$binding_fragment_path"
  else
    atomic_write_text "$binding_fragment_path" 600 < <(plugin_binding_text)
  fi

  if [[ -f $bindings_path ]]; then
    binding_temp=$(make_temp_in "$hypr_dir")
    cp -- "$bindings_path" "$binding_temp"
    if ! tail -c 1 "$binding_temp" | grep -q '^$'; then
      printf '\n' >>"$binding_temp"
    fi
    binding_include_text >>"$binding_temp"
    chmod --reference="$bindings_path" -- "$binding_temp"
    mv -f -- "$binding_temp" "$bindings_path"
  else
    atomic_write_text "$bindings_path" 600 < <(binding_include_text)
  fi
}

hypr_fragment_is_owned() {
  is_regular_file "$binding_fragment_path" || return 1
  local expected
  expected=$(make_temp_in "$hypr_dir")
  plugin_binding_text >"$expected"
  cmp -s -- "$expected" "$binding_fragment_path"
}

reload_hypr_if_available() {
  if command -v hyprctl >/dev/null 2>&1; then
    if (( restore_transaction_active )); then
      restore_live_hypr_dirty=1
    fi
    hyprctl reload >/dev/null || die "Hyprland rejected the configuration reload"
  else
    warn "hyprctl is unavailable; restart Hyprland to load the calendar binding"
  fi
}

check_hypr_config_errors() {
  if command -v hyprctl >/dev/null 2>&1; then
    local errors
    errors=$(hyprctl configerrors) || die "could not inspect Hyprland configuration errors"
    [[ -z $errors || $errors == 'no errors' || $errors == 'No errors' ]] ||
      die "Hyprland reported configuration errors: $errors"
  fi
}

reload_shell_if_available() {
  if command -v omarchy-shell >/dev/null 2>&1; then
    if (( restore_transaction_active )); then
      restore_live_shell_dirty=1
    fi
    omarchy-shell shell reloadConfig >/dev/null || die "omarchy-shell rejected the shell config reload"
  else
    warn "omarchy-shell is unavailable; restart the Omarchy shell to load the layout"
  fi
}

set_plugin_enabled() {
  local enabled=$1
  if command -v omarchy-shell >/dev/null 2>&1; then
    if (( restore_transaction_active )) && [[ $enabled == false ]]; then
      # The IPC may change live registry state even when a later command
      # rejects the operation.  Record the attempted disable before calling
      # it so rollback always makes a best effort to re-enable the plugin.
      restore_live_plugin_disabled=1
      restore_live_shell_dirty=1
    fi
    local result
    result=$(omarchy-shell shell setPluginEnabled "$PLUGIN_ID" "$enabled") ||
      die "omarchy-shell could not change plugin enabled state"
    [[ -z $result || $result == ok ]] || die "omarchy-shell refused plugin enabled state: $result"
  elif [[ ${ITSY_CALENDAR_SKIP_SHELL_IPC:-0} != 1 ]]; then
    die "omarchy-shell is required to manage plugin enabled state"
  else
    warn "skipping plugin enabled state because ITSY_CALENDAR_SKIP_SHELL_IPC=1"
  fi
}

query_uri_default() {
  if command -v xdg-mime >/dev/null 2>&1; then
    local result
    result=$(xdg-mime query default "x-scheme-handler/$URI_SCHEME" 2>/dev/null) || result=''
    # Desktop IDs are single-line values.  Ignore accidental diagnostics.
    printf '%s\n' "${result%%$'\n'*}"
  else
    printf '%s\n' ''
  fi
}

is_valid_uri_date() {
  local value=$1 year month day maximum
  [[ $value =~ ^([0-9]{4})-([0-9]{2})-([0-9]{2})$ ]] || return 1
  # CalendarLogic.parseDateKey (the QML service implementation) accepts
  # four-digit years from 0100 onward.  Keep this boundary here so malformed
  # deep links never reach IPC as a value the service cannot select.
  year=$((10#${BASH_REMATCH[1]}))
  month=$((10#${BASH_REMATCH[2]}))
  day=$((10#${BASH_REMATCH[3]}))
  (( year >= 100 && year <= 9999 )) || return 1
  (( month >= 1 && month <= 12 )) || return 1
  case $month in
    2)
      maximum=28
      if (( year % 400 == 0 || (year % 4 == 0 && year % 100 != 0) )); then
        maximum=29
      fi
      ;;
    4 | 6 | 9 | 11) maximum=30 ;;
    *) maximum=31 ;;
  esac
  (( day >= 1 && day <= maximum ))
}

perform_uri() {
  local uri=$1 value
  # Desktop launchers may hand arbitrary strings to Exec.  Invalid deep links
  # intentionally follow Itsycal's behavior and are silently ignored.
  if [[ $uri == "itsycal://date/now" ]]; then
    value=now
  elif [[ $uri =~ ^itsycal://date/([0-9]{4}-[0-9]{2}-[0-9]{2})$ ]]; then
    value=${BASH_REMATCH[1]}
    is_valid_uri_date "$value" || return 0
  else
    return 0
  fi

  require_command omarchy-shell
  local result
  result=$(omarchy-shell "$PLUGIN_ID" date "$value") ||
    die "could not deliver URI request to the running Omarchy shell"
  case $result in
    ok) ;;
    invalid-date) die "the Calendar service rejected URI date $value" ;;
    *) die "unexpected Calendar service response: ${result:-<empty>}" ;;
  esac
}

register_uri() {
  require_command xdg-mime
  mkdir -p -- "$uri_desktop_dir"
  if [[ -e $uri_desktop_path || -L $uri_desktop_path ]]; then
    die "URI desktop file path is already occupied: $uri_desktop_path"
  fi
  atomic_write_text "$uri_desktop_path" 600 <<EOF
[Desktop Entry]
Type=Application
Name=Itsy Calendar
Comment=Open a date in Itsy Calendar
Exec="$SETUP_DIR/setup" uri %u
NoDisplay=true
Terminal=false
MimeType=x-scheme-handler/$URI_SCHEME;
EOF
  # Record the generated bytes before changing the user's MIME association so
  # an IPC/xdg-mime failure can remove only this exact desktop entry.
  uri_desktop_owned_hash=$(sha256_file "$uri_desktop_path")
  xdg-mime default "itsy-calendar.desktop" "x-scheme-handler/$URI_SCHEME" ||
    die "could not register x-$URI_SCHEME URI handler"
  [[ $(query_uri_default) == itsy-calendar.desktop ]] ||
    die "URI handler registration was not accepted"
}

clear_uri_default_from_mimeapps() {
  local path temp changed
  local -a candidates=(
    "$xdg_config_home/mimeapps.list"
    "$xdg_data_home/applications/mimeapps.list"
    "$home_dir/.local/share/applications/mimeapps.list"
  )
  for path in "${candidates[@]}"; do
    [[ -f $path && ! -L $path ]] || continue
    temp=$(make_temp_in "$(dirname -- "$path")")
    awk -v scheme="x-scheme-handler/$URI_SCHEME" '
      index($0, scheme "=itsy-calendar.desktop") == 1 {next}
      {print}
    ' "$path" >"$temp"
    changed=$(cmp -s -- "$path" "$temp"; printf '%s' "$?")
    if [[ $changed != 0 ]]; then
      chmod --reference="$path" -- "$temp"
      mv -f -- "$temp" "$path"
    fi
  done
}

restore_uri_cas() {
  [[ $uri_enabled == true ]] || return 0
  local current
  current=$(query_uri_default)
  [[ $current == itsy-calendar.desktop ]] ||
    die "refusing to restore edited URI handler (found ${current:-none})"
  if [[ -n $uri_before_default ]]; then
    require_command xdg-mime
    xdg-mime default "$uri_before_default" "x-scheme-handler/$URI_SCHEME" ||
      die "could not restore previous URI handler: $uri_before_default"
    [[ $(query_uri_default) == "$uri_before_default" ]] ||
      die "URI handler did not restore to $uri_before_default"
  else
    # xdg-mime has no portable "unset" verb.  Remove only our exact key from
    # the standard user mimeapps files, preserving all unrelated associations.
    clear_uri_default_from_mimeapps
    [[ -z $(query_uri_default) ]] ||
      die "could not clear the Itsy Calendar URI handler without clobbering user state"
  fi
  if [[ -e $uri_desktop_path ]]; then
    local desktop_hash
    desktop_hash=$(sha256_file "$uri_desktop_path")
    [[ $desktop_hash == "$uri_desktop_owned_hash" ]] ||
      die "refusing to remove edited URI desktop file"
    remove_regular_file "$uri_desktop_path"
  fi
}

restore_uri_unchecked() {
  [[ $uri_enabled == true ]] || return 0
  local current
  current=$(query_uri_default)
  if [[ $current == itsy-calendar.desktop ]]; then
    if [[ -n $uri_before_default ]]; then
      xdg-mime default "$uri_before_default" "x-scheme-handler/$URI_SCHEME" || true
      [[ $(query_uri_default) == "$uri_before_default" ]] || {
        warn "rollback could not restore the previous URI handler"
        return 1
      }
    else
      # There is no portable xdg-mime unset operation.  Remove only our exact
      # association from the standard user files; a failed cleanup is reported
      # through the journal rather than silently touching another handler.
      clear_uri_default_from_mimeapps || true
      [[ -z $(query_uri_default) ]] || {
        warn "rollback could not clear the Itsy Calendar URI handler"
        return 1
      }
    fi
  fi
  if [[ $uri_desktop_before_exists == true ]]; then
    atomic_copy "$uri_desktop_before_backup" "$uri_desktop_path" "$uri_desktop_before_mode"
  else
    if [[ -e $uri_desktop_path ]]; then
      local owned_hash
      owned_hash=$(sha256_file "$uri_desktop_path")
      [[ -z ${uri_desktop_owned_hash:-} || $owned_hash == "$uri_desktop_owned_hash" ]] || {
        warn "rollback preserved edited URI desktop file: $uri_desktop_path"
        return 1
      }
      remove_regular_file "$uri_desktop_path"
    fi
  fi
}

download_file() {
  local url=$1 target=$2
  if command -v curl >/dev/null 2>&1; then
    curl --fail --silent --show-error --location --proto '=https,file' --tlsv1.2 --output "$target" -- "$url"
  elif command -v wget >/dev/null 2>&1; then
    wget --quiet --https-only --output-document="$target" -- "$url"
  else
    die "curl or wget is required to download the Calendar Engine"
  fi
}

engine_target_for_arch() {
  local machine=${ITSY_CALENDAR_ARCH:-}
  if [[ -z $machine ]]; then
    machine=$(uname -m)
  fi
  case "$machine" in
    x86_64 | amd64)
      ENGINE_TARGET=x86_64-unknown-linux-musl
      ENGINE_ASSET="itsy-calendar-engine-x86_64-unknown-linux-musl"
      ;;
    aarch64 | arm64)
      ENGINE_TARGET=aarch64-unknown-linux-musl
      ENGINE_ASSET="itsy-calendar-engine-aarch64-unknown-linux-musl"
      ;;
    *)
      die "unsupported architecture '$machine' (supported: x86_64, aarch64)"
      ;;
  esac
}

expected_engine_sha256() {
  require_command jq
  is_regular_file "$ENGINE_CHECKSUMS_MAP" || die "pinned engine checksum map is missing: $ENGINE_CHECKSUMS_MAP"
  EXPECTED_ENGINE_SHA256=$(jq -r --arg version "$ENGINE_VERSION" --arg target "$ENGINE_TARGET" '
    select(.version == $version) | .[$target] // empty
  ' "$ENGINE_CHECKSUMS_MAP")
  sha256_is_valid "$EXPECTED_ENGINE_SHA256" ||
    die "no released SHA-256 digest is pinned for $ENGINE_TARGET; release metadata is UNRELEASED"
}

engine_release_urls() {
  engine_target_for_arch
  local base=${ITSY_CALENDAR_ENGINE_RELEASE_BASE_URL:-"$ENGINE_RELEASE_REPOSITORY/releases/download/v$ENGINE_VERSION"}
  ENGINE_URL=${ITSY_CALENDAR_ENGINE_URL:-"$base/$ENGINE_ASSET"}
}

download_and_verify_engine() {
  engine_release_urls
  expected_engine_sha256
  [[ ! -L $engine_path ]] || die "refusing to replace symlinked Calendar Engine: $engine_path"
  mkdir -p -- "$engine_dir"
  local download_path actual
  download_path=$(make_temp_in "$engine_dir")
  download_file "$ENGINE_URL" "$download_path" || die "could not download Calendar Engine for $ENGINE_TARGET"
  actual=$(sha256_file "$download_path")
  [[ $actual == "$EXPECTED_ENGINE_SHA256" ]] ||
    die "Calendar Engine checksum mismatch (expected $EXPECTED_ENGINE_SHA256, found $actual)"
  chmod 755 -- "$download_path"
  mv -f -- "$download_path" "$engine_path"
  ENGINE_NEW_HASH=$actual
  log "installed verified Calendar Engine $ENGINE_VERSION ($ENGINE_TARGET)"
}

install_local_engine() {
  local source=${engine_local_path:-}
  [[ -n $source ]] || die "local engine path is empty"
  is_regular_file "$source" || die "--engine-path must name a regular file: $source"
  [[ ! -L $engine_path ]] || die "refusing to replace symlinked Calendar Engine: $engine_path"
  mkdir -p -- "$engine_dir"
  local temp
  temp=$(make_temp_in "$engine_dir")
  cp -- "$source" "$temp"
  chmod 755 -- "$temp"
  mv -f -- "$temp" "$engine_path"
  ENGINE_NEW_HASH=$(sha256_file "$engine_path")
  warn "installed a local development engine from $source; this is not a release artifact"
}

engine_before_snapshot() {
  local backup=$backup_dir/engine.before
  snapshot_file "$engine_path" "$backup"
  engine_before_exists=$SNAP_EXISTS
  engine_before_hash=$SNAP_HASH
  engine_before_backup=$SNAP_BACKUP
  engine_before_mode=$SNAP_MODE
}

engine_current_is_owned() {
  [[ $(current_hash_or_absent "$engine_path") == "$engine_owned_hash" ]]
}

compare_shell_owned() {
  local current
  current=$(current_hash_or_absent "$shell_config_path")
  [[ $current == "$shell_owned_hash" ]] ||
    die "shell config was edited after setup (expected $shell_owned_hash, found $current)"
}

compare_hypr_owned() {
  local current
  current=$(current_hash_or_absent "$bindings_path")
  [[ $current == "$bindings_owned_hash" ]] ||
    die "Hyprland bindings were edited after setup (expected $bindings_owned_hash, found $current)"
  current=$(current_hash_or_absent "$binding_fragment_path")
  [[ $current == "$fragment_owned_hash" ]] ||
    die "Itsy Calendar Hypr fragment was edited after setup (expected $fragment_owned_hash, found $current)"
}

compare_engine_owned() {
  local current
  current=$(current_hash_or_absent "$engine_path")
  [[ $current == "$engine_owned_hash" ]] ||
    die "Calendar Engine was edited or replaced after setup (expected $engine_owned_hash, found $current)"
}

restore_transaction_snapshot() {
  local path=$1 backup=$2 prefix=$3 current
  snapshot_file "$path" "$backup"
  printf -v "restore_owned_${prefix}_exists" '%s' "$SNAP_EXISTS"
  printf -v "restore_owned_${prefix}_backup" '%s' "$SNAP_BACKUP"
  printf -v "restore_owned_${prefix}_mode" '%s' "$SNAP_MODE"
  current=$(current_hash_or_absent "$path")
  if [[ $prefix == uri ]]; then
    restore_expected_uri_desktop=$current
  else
    printf -v "restore_expected_${prefix}" '%s' "$current"
  fi
}

begin_restore_transaction() {
  restore_kind=$1
  restore_original_journal_status=$journal_status
  restore_live_shell_dirty=0
  restore_live_hypr_dirty=0
  restore_live_plugin_disabled=0
  restore_backup_dir="$backup_dir/restore-$BASHPID"
  [[ ! -e $restore_backup_dir && ! -L $restore_backup_dir ]] ||
    die "a previous restore transaction is still present: $restore_backup_dir"
  mkdir_private "$restore_backup_dir"
  restore_snapshot_initializing=1
  restore_transaction_snapshot "$shell_config_path" "$restore_backup_dir/shell.before" shell
  restore_transaction_snapshot "$bindings_path" "$restore_backup_dir/bindings.before" bindings
  restore_transaction_snapshot "$binding_fragment_path" "$restore_backup_dir/fragment.before" fragment
  restore_transaction_snapshot "$engine_path" "$restore_backup_dir/engine.before" engine
  restore_transaction_snapshot "$journal_path" "$restore_backup_dir/journal.before" journal
  restore_owned_uri_exists=false
  restore_owned_uri_backup=''
  restore_owned_uri_mode=600
  restore_expected_uri_desktop=''
  restore_expected_uri_default=''
  restore_expected_uri_set=0
  restore_before_uri_default=''
  if [[ $uri_enabled == true ]]; then
    restore_transaction_snapshot "$uri_desktop_path" "$restore_backup_dir/uri-desktop.before" uri
    restore_before_uri_default=$(query_uri_default)
    restore_expected_uri_default=$restore_before_uri_default
    restore_expected_uri_set=1
  fi
  restore_snapshot_initializing=0
  restore_transaction_active=1
}

restore_transaction_mark() {
  local target=$1 path
  case $target in
    shell) path=$shell_config_path ;;
    bindings) path=$bindings_path ;;
    fragment) path=$binding_fragment_path ;;
    engine) path=$engine_path ;;
    journal) path=$journal_path ;;
    uri)
      restore_expected_uri_desktop=$(current_hash_or_absent "$uri_desktop_path")
      restore_expected_uri_default=$(query_uri_default)
      restore_expected_uri_set=1
      return 0
      ;;
    *) die "unknown restore transaction target: $target" ;;
  esac
  printf -v "restore_expected_${target}" '%s' "$(current_hash_or_absent "$path")"
}

restore_transaction_inject() {
  local boundary=$1
  [[ ${ITSY_CALENDAR_FAIL_AFTER:-} == "$boundary" ]] || return 0
  die "injected restore failure after $boundary mutation"
}

restore_transaction_file() {
  local path=$1 expected=$2 exists=$3 backup=$4 mode=$5
  restore_snapshot_cas "$path" "$expected" "$exists" "$backup" "$mode"
}

restore_transaction_uri() {
  [[ $uri_enabled == true ]] || return 0
  local current
  current=$(query_uri_default)
  [[ $current == "$restore_expected_uri_default" ]] ||
    die "cannot roll back an edited URI handler (expected ${restore_expected_uri_default:-none}, found ${current:-none})"
  if [[ $current != "$restore_before_uri_default" ]]; then
    if [[ -n $restore_before_uri_default ]]; then
      xdg-mime default "$restore_before_uri_default" "x-scheme-handler/$URI_SCHEME" ||
        die "could not roll back the URI handler"
      [[ $(query_uri_default) == "$restore_before_uri_default" ]] || die "URI handler rollback was not accepted"
    else
      clear_uri_default_from_mimeapps
      [[ -z $(query_uri_default) ]] || die "could not clear the URI handler during rollback"
    fi
  fi
  restore_transaction_file "$uri_desktop_path" "$restore_expected_uri_desktop" \
    "$restore_owned_uri_exists" "$restore_owned_uri_backup" "$restore_owned_uri_mode"
}

restore_live_plugin() {
  local result
  command -v omarchy-shell >/dev/null 2>&1 || {
    warn "cannot restore live plugin state: omarchy-shell is unavailable"
    return 1
  }
  result=$(omarchy-shell shell setPluginEnabled "$PLUGIN_ID" true) || {
    warn "could not re-enable the Calendar plugin in the live shell"
    return 1
  }
  [[ -z $result || $result == ok ]] || {
    warn "live shell refused Calendar plugin re-enable: $result"
    return 1
  }
}

restore_live_shell() {
  local result
  command -v omarchy-shell >/dev/null 2>&1 || {
    warn "cannot restore live shell state: omarchy-shell is unavailable"
    return 1
  }
  result=$(omarchy-shell shell reloadConfig) || {
    warn "could not reload the live Omarchy shell during rollback"
    return 1
  }
  [[ -z $result || $result == ok ]] || {
    warn "live Omarchy shell rejected the rollback reload: $result"
    return 1
  }
}

restore_live_hypr() {
  local errors
  command -v hyprctl >/dev/null 2>&1 || {
    warn "cannot restore live Hyprland state: hyprctl is unavailable"
    return 1
  }
  hyprctl reload >/dev/null || {
    warn "could not reload live Hyprland during rollback"
    return 1
  }
  errors=$(hyprctl configerrors) || {
    warn "could not inspect Hyprland errors after rollback"
    return 1
  }
  [[ -z $errors || $errors == 'no errors' || $errors == 'No errors' ]] || {
    warn "Hyprland reported rollback configuration errors: $errors"
    return 1
  }
}

restore_live_state() {
  local failed=0
  if (( restore_live_shell_dirty )); then
    restore_live_shell || failed=1
  fi
  if (( restore_live_hypr_dirty )); then
    restore_live_hypr || failed=1
  fi
  return "$failed"
}

rollback_restore_transaction() {
  local reason=${1:-1} failed=0 journal_failed=0 current_journal plugin_before_hash
  (( restore_rollback_active )) && return 0
  restore_rollback_active=1
  restore_transaction_active=0
  warn "$restore_kind failed; attempting compare-and-swap rollback"
  if (( restore_live_plugin_disabled )); then
    # PluginRegistry.setEnabled(true) persists shell.json through Omarchy's
    # shellConfigMutator.  Re-enable before restoring the disk snapshot, then
    # include that write in the immediate CAS expectation so the exact
    # pre-operation shell bytes are restored below.
    plugin_before_hash=$(current_hash_or_absent "$shell_config_path")
    if [[ $plugin_before_hash != "$restore_expected_shell" ]]; then
      warn "refusing live plugin rollback after shell edit (expected $restore_expected_shell, found $plugin_before_hash)"
      failed=1
    else
      if ! restore_live_plugin; then failed=1; fi
      if ! restore_transaction_mark shell; then failed=1; fi
    fi
  fi
  if ! restore_transaction_file "$shell_config_path" "$restore_expected_shell" \
    "$restore_owned_shell_exists" "$restore_owned_shell_backup" "$restore_owned_shell_mode"; then failed=1; fi
  if ! restore_transaction_file "$bindings_path" "$restore_expected_bindings" \
    "$restore_owned_bindings_exists" "$restore_owned_bindings_backup" "$restore_owned_bindings_mode"; then failed=1; fi
  if ! restore_transaction_file "$binding_fragment_path" "$restore_expected_fragment" \
    "$restore_owned_fragment_exists" "$restore_owned_fragment_backup" "$restore_owned_fragment_mode"; then failed=1; fi
  if ! restore_transaction_uri; then failed=1; fi
  if ! restore_transaction_file "$engine_path" "$restore_expected_engine" \
    "$restore_owned_engine_exists" "$restore_owned_engine_backup" "$restore_owned_engine_mode"; then failed=1; fi
  if ! restore_transaction_file "$journal_path" "$restore_expected_journal" \
    "$restore_owned_journal_exists" "$restore_owned_journal_backup" "$restore_owned_journal_mode"; then
    failed=1
    journal_failed=1
  fi
  if ! restore_live_state; then
    failed=1
  fi
  if (( failed )); then
    current_journal=$(current_hash_or_absent "$journal_path")
    if (( ! journal_failed )) || [[ $current_journal == "$restore_expected_journal" ]]; then
      journal_status=recovery-required
      write_journal recovery-required || warn "could not persist recovery-required journal status"
    else
      warn "rollback could not safely update the edited setup journal"
    fi
    warn "rollback was incomplete; inspect $journal_path and $restore_backup_dir"
  else
    rm -rf -- "$restore_backup_dir"
    restore_backup_dir=''
    restore_kind=''
  fi
  return "$reason"
}

rollback_install() {
  local reason=${1:-1}
  (( rollback_active )) && return 0
  rollback_active=1
  transaction_active=0
  warn "installation failed; attempting compare-and-swap rollback"
  local failed=0
  if [[ -n ${shell_owned_hash:-} ]]; then
    restore_snapshot_cas "$shell_config_path" "$shell_owned_hash" "$shell_before_exists" "$shell_before_backup" "$shell_before_mode" || failed=1
  fi
  if [[ -n ${bindings_owned_hash:-} ]]; then
    restore_snapshot_cas "$bindings_path" "$bindings_owned_hash" "$bindings_before_exists" "$bindings_before_backup" "$bindings_before_mode" || failed=1
  fi
  if [[ -n ${fragment_owned_hash:-} ]]; then
    restore_snapshot_cas "$binding_fragment_path" "$fragment_owned_hash" "$fragment_before_exists" "$fragment_before_backup" "$fragment_before_mode" || failed=1
  fi
  if [[ -n ${engine_owned_hash:-} ]]; then
    restore_snapshot_cas "$engine_path" "$engine_owned_hash" "$engine_before_exists" "$engine_before_backup" "$engine_before_mode" || failed=1
  fi
  if [[ ${uri_enabled:-false} == true ]]; then
    restore_uri_unchecked || failed=1
  fi
  if (( failed )); then
    warn "rollback was incomplete; inspect $journal_path and run ./setup doctor"
    return "$reason"
  fi
  remove_regular_file "$journal_path"
  rm -rf -- "$backup_dir"
  return "$reason"
}

rollback_shortcut() {
  local reason=${1:-1} current mode failed=0 temp
  (( shortcut_rollback_active )) && return 0
  shortcut_rollback_active=1
  shortcut_transaction_active=0
  if [[ -n $shortcut_new_hash ]]; then
    current=$(current_hash_or_absent "$binding_fragment_path")
    if [[ $current == "$shortcut_new_hash" ]]; then
      binding_chord=$shortcut_old_chord
      if [[ -e $binding_fragment_path ]]; then mode=$(stat -c '%a' -- "$binding_fragment_path"); else mode=600; fi
      temp=$(make_temp_in "$hypr_dir")
      plugin_binding_text >"$temp"
      chmod "$mode" -- "$temp"
      mv -f -- "$temp" "$binding_fragment_path"
    else
      warn "shortcut rollback preserved an edited Hypr fragment"
      failed=1
    fi
  fi
  if (( ! failed )); then
    fragment_owned_hash=$shortcut_old_hash
    if ! write_journal installed; then failed=1; fi
    if command -v hyprctl >/dev/null 2>&1; then
      hyprctl reload >/dev/null || failed=1
    fi
  fi
  if (( failed )); then
    warn "shortcut rollback was incomplete; inspect $journal_path and run ./setup doctor"
  fi
  return "$reason"
}

handle_setup_error() {
  local status=$?
  if [[ $BASHPID == "$main_bash_pid" ]] && (( snapshot_initializing )); then
    snapshot_initializing=0
    rm -rf -- "$backup_dir"
    rmdir -- "$state_dir" 2>/dev/null || true
  elif [[ $BASHPID == "$main_bash_pid" ]] && (( restore_snapshot_initializing )); then
    restore_snapshot_initializing=0
    rm -rf -- "$restore_backup_dir"
  elif [[ $BASHPID == "$main_bash_pid" ]] && (( restore_transaction_active )) && (( ! restore_rollback_active )); then
    rollback_restore_transaction "$status" || true
  elif [[ $BASHPID == "$main_bash_pid" ]] && (( shortcut_transaction_active )) && (( ! shortcut_rollback_active )); then
    rollback_shortcut "$status" || true
  elif [[ $BASHPID == "$main_bash_pid" ]] && (( transaction_active )) && (( ! rollback_active )); then
    rollback_install "$status" || true
  fi
  exit "$status"
}

# A failed mutation must not leave half of the integration installed.  The
# rollback itself is compare-and-swap guarded, so a concurrent/user edit is
# reported and preserved rather than overwritten.
trap handle_setup_error ERR

initialize_snapshots() {
  mkdir_private "$state_dir"
  if [[ -e $backup_dir || -L $backup_dir ]]; then
    [[ -d $backup_dir && ! -L $backup_dir ]] || die "setup backup path is not a directory: $backup_dir"
    # A backup directory with no journal is ambiguous and must not be reused.
    [[ -f $journal_path ]] || die "orphaned setup backups found; inspect $backup_dir before retrying"
  fi
  snapshot_initializing=1
  mkdir -p -- "$backup_dir"
  snapshot_file "$shell_config_path" "$backup_dir/shell.before"
  shell_before_exists=$SNAP_EXISTS
  shell_before_hash=$SNAP_HASH
  shell_before_backup=$SNAP_BACKUP
  shell_before_mode=$SNAP_MODE
  capture_shell_before_layout "$(setup_source_file)"
  snapshot_file "$bindings_path" "$backup_dir/bindings.before"
  bindings_before_exists=$SNAP_EXISTS
  bindings_before_hash=$SNAP_HASH
  bindings_before_backup=$SNAP_BACKUP
  bindings_before_mode=$SNAP_MODE
  snapshot_file "$binding_fragment_path" "$backup_dir/fragment.before"
  fragment_before_exists=$SNAP_EXISTS
  fragment_before_hash=$SNAP_HASH
  fragment_before_backup=$SNAP_BACKUP
  fragment_before_mode=$SNAP_MODE
  engine_before_snapshot
  uri_enabled=false
  uri_before_default=''
  empty_snapshot_globals uri_desktop_before
  if [[ ${register_uri_requested:-false} == true ]]; then
    require_command xdg-mime
    uri_enabled=true
    uri_before_default=$(query_uri_default)
    snapshot_file "$uri_desktop_path" "$backup_dir/uri-desktop.before"
    uri_desktop_before_exists=$SNAP_EXISTS
    uri_desktop_before_hash=$SNAP_HASH
    uri_desktop_before_backup=$SNAP_BACKUP
    uri_desktop_before_mode=$SNAP_MODE
    [[ $uri_desktop_before_exists == false ]] || die "URI desktop file path is already occupied: $uri_desktop_path"
  fi
  shell_owned_hash=''
  shell_user_changed=false
  bindings_owned_hash=''
  fragment_owned_hash=''
  engine_owned_hash=''
  uri_desktop_owned_hash=''
  snapshot_initializing=0
}

perform_install() {
  register_uri_requested=${register_uri_requested:-false}
  require_setup_prerequisites
  if [[ -f $journal_path ]]; then
    load_journal
    case "$journal_status" in
      installed)
        [[ $register_uri_requested == false || $uri_enabled == true ]] ||
          die "URI registration choice changed; uninstall first or keep the original choice"
        shell_layout_is_plugin_owned "$shell_config_path" ||
          die "shell layout is edited or ambiguous; use doctor to inspect ownership"
        compare_hypr_owned
        compare_engine_owned
        log "Itsy Calendar setup is already installed"
        return 0
        ;;
      installing | recovery-required)
        die "setup journal requires recovery; run ./setup doctor before retrying"
        ;;
      disabled)
        # A disabled installation can be re-enabled using its original
        # snapshots.  New URI registration is not silently added here.
        [[ $register_uri_requested == false || $uri_enabled == true ]] ||
          die "URI registration choice changed; uninstall first or keep the original choice"
        ;;
      engine-only)
        die "an engine-only installation exists; uninstall it before full setup"
        ;;
      *)
        die "cannot install with setup journal status $journal_status"
        ;;
    esac
  else
    initialize_snapshots
  fi

  transaction_active=1
  if [[ $journal_status == none ]]; then
    write_journal installing
  fi
  if [[ -n ${engine_local_path:-} ]]; then
    install_local_engine
  elif [[ -z ${engine_owned_hash:-} || ! -f $engine_path ]]; then
    download_and_verify_engine
  else
    # Existing verified engine ownership is reused only when its journal hash
    # still matches.  This keeps repeated setup calls deterministic.
    compare_engine_owned
    ENGINE_NEW_HASH=$engine_owned_hash
  fi
  engine_owned_hash=${ENGINE_NEW_HASH:-$(sha256_file "$engine_path")}
  write_journal installing

  local source
  source=$(setup_source_file)
  if [[ $journal_status == disabled ]]; then
    # Restore the exact plugin entry/settings captured during disable while
    # preserving unrelated edits made to the disabled shell configuration.
    restore_disabled_entry_structurally "$source" "$shell_config_path"
  else
    replace_clock_atomically "$source" "$shell_config_path"
  fi
  shell_owned_hash=$(sha256_file "$shell_config_path")
  shell_installed_entry_json=$(shell_plugin_entry_json "$shell_config_path")
  [[ -n $shell_installed_entry_json ]] || die "could not record the installed Itsy Calendar entry"
  if [[ $journal_status == disabled ]]; then
    shell_disabled_entry_json=''
  fi
  write_journal installing
  prepare_hypr_changes
  bindings_owned_hash=$(sha256_file "$bindings_path")
  fragment_owned_hash=$(sha256_file "$binding_fragment_path")
  write_journal installing
  reload_shell_if_available
  reload_hypr_if_available
  set_plugin_enabled true
  # IPC may persist enabled state in shell.json; include that final byte state
  # in the ownership CAS rather than restoring over it blindly later.
  shell_owned_hash=$(sha256_file "$shell_config_path")
  if [[ $uri_enabled == true ]]; then
    register_uri
    uri_desktop_owned_hash=$(sha256_file "$uri_desktop_path")
  else
    uri_desktop_owned_hash=''
  fi
  write_journal installing
  write_journal installed
  transaction_active=0
  log "Itsy Calendar installed"
}

perform_install_engine_only() {
  register_uri_requested=false
  require_setup_prerequisites
  if [[ -f $journal_path ]]; then
    load_journal
    case "$journal_status" in
      installed | disabled | engine-only) ;;
      *) die "cannot update Calendar Engine with setup journal status $journal_status" ;;
    esac
    compare_engine_owned
    local retained_status=$journal_status
    if [[ -n ${engine_local_path:-} ]]; then
      install_local_engine
    else
      download_and_verify_engine
    fi
    engine_owned_hash=$ENGINE_NEW_HASH
    write_journal "$retained_status"
    log "Calendar Engine updated"
    return 0
  fi
  initialize_snapshots
  # Engine-only mode has no system integration snapshots to own; leave them
  # absent in the journal while keeping a safe CAS record for the binary.
  shell_before_exists=false; shell_before_hash=''; shell_before_backup=''; shell_before_mode=600
  bindings_before_exists=false; bindings_before_hash=''; bindings_before_backup=''; bindings_before_mode=600
  fragment_before_exists=false; fragment_before_hash=''; fragment_before_backup=''; fragment_before_mode=600
  uri_enabled=false; uri_before_default=''; uri_desktop_owned_hash=''; empty_snapshot_globals uri_desktop_before
  transaction_active=1
  write_journal installing
  if [[ -n ${engine_local_path:-} ]]; then
    install_local_engine
  else
    download_and_verify_engine
  fi
  engine_owned_hash=$ENGINE_NEW_HASH
  shell_owned_hash=''; bindings_owned_hash=''; fragment_owned_hash=''
  write_journal installing
  write_journal engine-only
  transaction_active=0
  log "Calendar Engine installed"
}

preflight_restore() {
  local check_engine=${1:-true}
  [[ $journal_status != recovery-required && $journal_status != installing ]] || die "setup journal requires manual recovery"
  [[ ! -L $shell_config_path ]] || die "refusing to restore symlinked shell config: $shell_config_path"
  if [[ $journal_status == engine-only ]]; then
    if [[ $check_engine == true ]]; then
      compare_engine_owned
    fi
    return 0
  fi
  if [[ $journal_status == disabled ]]; then
    shell_layout_is_stock_owned "$shell_config_path" ||
      die "shell layout is edited or ambiguous (expected one stock clock entry)"
  else
    shell_layout_is_plugin_owned "$shell_config_path" ||
      die "shell layout is edited or ambiguous (expected one Itsy Calendar entry and no stock clock)"
  fi
  compare_hypr_owned
  if [[ $check_engine == true ]]; then
    compare_engine_owned
  fi
  if [[ $uri_enabled == true ]]; then
    [[ $(query_uri_default) == itsy-calendar.desktop ]] || die "URI handler was edited after setup"
    [[ $(current_hash_or_absent "$uri_desktop_path") == "$uri_desktop_owned_hash" ]] ||
      die "URI desktop file was edited after setup"
  fi
}

perform_disable() {
  [[ -f $journal_path ]] || die "Itsy Calendar is not installed"
  load_journal
  [[ $journal_status == installed ]] || {
    [[ $journal_status == disabled ]] && { log "Itsy Calendar is already disabled"; return 0; }
    die "cannot disable setup journal status $journal_status"
  }
  preflight_restore false
  if [[ $(current_hash_or_absent "$shell_config_path") != "$shell_owned_hash" ]]; then
    shell_user_changed=true
  fi
  begin_restore_transaction disable
  restore_stock_structurally "$shell_config_path" "$shell_config_path"
  restore_transaction_mark shell
  restore_transaction_inject shell
  restore_snapshot_cas "$bindings_path" "$bindings_owned_hash" "$bindings_before_exists" "$bindings_before_backup" "$bindings_before_mode"
  restore_transaction_mark bindings
  restore_snapshot_cas "$binding_fragment_path" "$fragment_owned_hash" "$fragment_before_exists" "$fragment_before_backup" "$fragment_before_mode"
  restore_transaction_mark fragment
  restore_transaction_inject hypr
  restore_uri_cas
  restore_transaction_mark uri
  # Disable after restoring the stock layout so the widget does not remain
  # mounted in a running shell.  Its resulting shell.json is still CAS-owned.
  set_plugin_enabled false
  restore_transaction_mark shell
  restore_transaction_inject plugin
  reload_shell_if_available
  reload_hypr_if_available
  shell_owned_hash=$(current_hash_or_absent "$shell_config_path")
  bindings_owned_hash=$(current_hash_or_absent "$bindings_path")
  fragment_owned_hash=$(current_hash_or_absent "$binding_fragment_path")
  write_journal disabled
  restore_transaction_mark journal
  restore_transaction_active=0
  rm -rf -- "$restore_backup_dir"
  restore_backup_dir=''
  restore_kind=''
  restore_live_shell_dirty=0
  restore_live_hypr_dirty=0
  restore_live_plugin_disabled=0
  log "Itsy Calendar disabled; settings and Calendar Store were retained"
}

perform_uninstall() {
  [[ -f $journal_path ]] || die "Itsy Calendar setup is not installed"
  load_journal
  preflight_restore
  begin_restore_transaction uninstall
  if [[ $journal_status != engine-only ]]; then
    if [[ $journal_status == installed ]]; then
      uninstall_shell_structurally "$shell_config_path" "$shell_config_path"
    else
      uninstall_disabled_shell_structurally "$shell_config_path"
    fi
    restore_transaction_mark shell
    restore_transaction_inject shell
    restore_snapshot_cas "$bindings_path" "$bindings_owned_hash" "$bindings_before_exists" "$bindings_before_backup" "$bindings_before_mode"
    restore_transaction_mark bindings
    restore_snapshot_cas "$binding_fragment_path" "$fragment_owned_hash" "$fragment_before_exists" "$fragment_before_backup" "$fragment_before_mode"
    restore_transaction_mark fragment
    restore_transaction_inject hypr
    restore_uri_cas
    restore_transaction_mark uri
    reload_shell_if_available
    reload_hypr_if_available
  fi
  restore_snapshot_cas "$engine_path" "$engine_owned_hash" "$engine_before_exists" "$engine_before_backup" "$engine_before_mode"
  restore_transaction_mark engine
  restore_transaction_inject engine
  # Journal deletion is the final managed mutation.  Keep the transaction
  # active until it has been CAS-marked absent so any failure can restore the
  # complete pre-uninstall state, including the journal itself.
  restore_transaction_mark journal
  remove_regular_file "$journal_path"
  restore_transaction_mark journal
  restore_transaction_inject journal
  restore_transaction_active=0
  rm -rf -- "$restore_backup_dir"
  restore_backup_dir=''
  restore_kind=''
  restore_live_shell_dirty=0
  restore_live_hypr_dirty=0
  restore_live_plugin_disabled=0
  rm -rf -- "$backup_dir"
  rmdir -- "$state_dir" 2>/dev/null || true
  log "Itsy Calendar uninstalled; settings and Calendar Store were retained"
}

doctor_shell_status() {
  if [[ ! -f $shell_config_path ]]; then
    printf '%s\n' "shell: absent (Omarchy defaults are in use)"
    return 0
  fi
  if ! validate_shell_config "$shell_config_path" >/dev/null 2>&1; then
    printf '%s\n' 'shell: invalid JSON or bar layout'
    return 0
  fi
  local stock plugin
  stock=$(clock_count "$shell_config_path" "$STOCK_CLOCK_ID")
  plugin=$(clock_count "$shell_config_path" "$PLUGIN_ID")
  printf 'shell: stock=%s itsy=%s\n' "$stock" "$plugin"
  if [[ $stock == 1 && $plugin == 0 ]]; then
    printf '%s\n' 'shell: stock clock active'
  elif [[ $stock == 0 && $plugin == 1 ]]; then
    printf '%s\n' 'shell: Itsy Calendar clock active'
  else
    printf '%s\n' 'shell: ambiguous clock layout'
  fi
  if [[ ${journal_status:-none} == installed ]] && shell_layout_is_plugin_owned "$shell_config_path"; then
    printf '%s\n' 'shell: structural ownership check passed'
  elif [[ ${journal_status:-none} == disabled ]] && shell_layout_is_stock_owned "$shell_config_path"; then
    printf '%s\n' 'shell: structural disabled-state check passed'
  elif [[ -n ${shell_owned_hash:-} ]]; then
    printf '%s\n' 'shell: edited or ambiguous after setup'
  fi
}

perform_doctor() {
  printf 'Itsy Calendar setup doctor (plugin %s)\n' "$PLUGIN_ID"
  if [[ -f $journal_path ]]; then
    load_journal
    printf 'journal: %s (%s)\n' "$journal_path" "$journal_status"
  else
    printf 'journal: absent (%s)\n' "$journal_path"
  fi
  if [[ -f $engine_path ]]; then
    local engine_hash
    engine_hash=$(sha256_file "$engine_path")
    printf 'engine: %s (%s)\n' "$engine_path" "$engine_hash"
    [[ -x $engine_path ]] && printf '%s\n' 'engine: executable' || printf '%s\n' 'engine: not executable'
    if [[ -n ${engine_owned_hash:-} ]]; then
      [[ $engine_hash == "$engine_owned_hash" ]] && printf '%s\n' 'engine: ownership check passed' || printf '%s\n' 'engine: edited or replaced'
    fi
  else
    printf 'engine: absent (%s)\n' "$engine_path"
  fi
  doctor_shell_status
  if [[ -f $bindings_path ]]; then
    if [[ -n ${bindings_owned_hash:-} ]]; then
      printf 'hypr bindings: %s\n' "$( [[ $(current_hash_or_absent "$bindings_path") == "$bindings_owned_hash" ]] && echo owned || echo edited )"
    else
      printf 'hypr bindings: present\n'
    fi
  else
    printf '%s\n' 'hypr bindings: absent'
  fi
  if [[ -f $binding_fragment_path ]]; then
    if [[ -n ${fragment_owned_hash:-} ]]; then
      printf 'hypr fragment: %s\n' "$( [[ $(current_hash_or_absent "$binding_fragment_path") == "$fragment_owned_hash" ]] && echo owned || echo edited )"
    else
      printf '%s\n' 'hypr fragment: present without setup ownership'
    fi
  else
    printf '%s\n' 'hypr fragment: absent'
  fi
  if [[ ${uri_enabled:-false} == true ]]; then
    local uri_current
    uri_current=$(query_uri_default)
    printf 'URI: current=%s\n' "$uri_current"
    if [[ $uri_current == itsy-calendar.desktop && $(current_hash_or_absent "$uri_desktop_path") == "$uri_desktop_owned_hash" ]]; then
      printf '%s\n' 'URI: ownership check passed'
    else
      printf '%s\n' 'URI: edited or replaced after setup'
    fi
  else
    printf '%s\n' 'URI: opt-in not recorded'
  fi
}

perform_shortcut() {
  local requested=$1 normalized mode temp
  [[ -f $journal_path ]] || die "Itsy Calendar is not installed"
  load_journal
  [[ $journal_status == installed ]] || die "shortcut changes require an installed Itsy Calendar"
  validate_shortcut_chord "$requested"
  normalized=$SHORTCUT_NORMALIZED
  compare_hypr_owned
  [[ $normalized != "$binding_chord" ]] || {
    log "Itsy Calendar shortcut is already $binding_chord"
    return 0
  }

  shortcut_old_chord=$binding_chord
  shortcut_old_hash=$fragment_owned_hash
  shortcut_new_hash=''
  binding_chord=$normalized
  shortcut_transaction_active=1
  write_journal installing
  if [[ -e $binding_fragment_path ]]; then mode=$(stat -c '%a' -- "$binding_fragment_path"); else mode=600; fi
  temp=$(make_temp_in "$hypr_dir")
  plugin_binding_text >"$temp"
  chmod "$mode" -- "$temp"
  mv -f -- "$temp" "$binding_fragment_path"
  shortcut_new_hash=$(sha256_file "$binding_fragment_path")
  fragment_owned_hash=$shortcut_new_hash
  write_journal installing
  reload_hypr_if_available
  check_hypr_config_errors
  write_journal installed
  shortcut_transaction_active=0
  log "Itsy Calendar shortcut set to $binding_chord"
}

version_is_valid() {
  [[ $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
}

emit_update_error() {
  local code=$1 message=$2 retryable=$3
  jq -cn --arg code "$code" --arg message "$message" --argjson retryable "$retryable" \
    '{protocol:1,ok:false,error:{code:$code,message:$message,retryable:$retryable}}'
}

perform_check_update() {
  local latest response api_url
  require_command jq
  load_engine_version
  if [[ -n ${ITSY_CALENDAR_LATEST_VERSION:-} ]]; then
    latest=$ITSY_CALENDAR_LATEST_VERSION
  else
    api_url=${ITSY_CALENDAR_RELEASE_API_URL:-"https://api.github.com/repos/ajanraj/itsy-calendar/releases/latest"}
    if command -v curl >/dev/null 2>&1; then
      response=$(curl --fail --silent --show-error --location --proto '=https' --tlsv1.2 --header 'Accept: application/vnd.github+json' --output - -- "$api_url") || {
        emit_update_error update_check_failed "could not query the Itsy Calendar release endpoint" true
        return 1
      }
    elif command -v wget >/dev/null 2>&1; then
      response=$(wget --quiet --output-document=- -- "$api_url") || {
        emit_update_error update_check_failed "could not query the Itsy Calendar release endpoint" true
        return 1
      }
    else
      emit_update_error missing_downloader "curl or wget is required for update checks" false
      return 1
    fi
    if ! latest=$(jq -r '.tag_name // empty' <<<"$response"); then
      emit_update_error invalid_release "release endpoint returned invalid JSON" true
      return 1
    fi
    latest=${latest#v}
  fi
  version_is_valid "$latest" || {
    emit_update_error invalid_release "release endpoint returned an invalid version" true
    return 1
  }
  local available=false
  if [[ "$(printf '%s\n' "$ENGINE_VERSION" "$latest" | sort -V | tail -n 1)" != "$ENGINE_VERSION" ]]; then
    available=true
  fi
  jq -cn --arg current "$ENGINE_VERSION" --arg latest "$latest" --argjson available "$available" \
    '{protocol:1,ok:true,data:{current:$current,latest:$latest,available:$available}}'
}
