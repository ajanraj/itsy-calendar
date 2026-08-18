#!/usr/bin/env bash

set -euo pipefail
IFS=$'\n\t'

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
ROOT_DIR=${1:-"$SCRIPT_DIR/.."}
MANIFEST="$ROOT_DIR/manifest.json"
qml_import_root=''

cleanup_qml_imports() {
  if [[ -n $qml_import_root ]]; then
    rm -rf -- "$qml_import_root"
  fi
}
trap cleanup_qml_imports EXIT

fail() {
  printf 'validate-plugin: %s\n' "$*" >&2
  exit 1
}

command -v jq >/dev/null 2>&1 || fail "jq is required"
[[ -f $MANIFEST && ! -L $MANIFEST ]] || fail "manifest.json not found at $MANIFEST"
jq -e . "$MANIFEST" >/dev/null || fail "manifest.json is not valid JSON"

jq -e '
  .schemaVersion == 1 and
  (.id | type == "string" and test("^[A-Za-z0-9][A-Za-z0-9._-]*$") and startswith("omarchy.") | not) and
  (.name | type == "string" and length > 0) and
  (.version | type == "string" and length > 0) and
  (.kinds | type == "array" and length > 0) and
  (.entryPoints | type == "object") and
  (has("clonedFrom") | not) and
  (((.omarchy? // {}) | type == "object" and has("clonedFrom")) | not)
' "$MANIFEST" >/dev/null || fail "manifest fields, id, or marketplace metadata are invalid"

while IFS= read -r entry_json; do
  entry=$(jq -r . <<<"$entry_json")
  [[ -n $entry && $entry != /* && $entry != *".."* && $entry != *$'\n'* ]] ||
    fail "entry point is not a safe relative path: $entry"
  [[ -f $ROOT_DIR/$entry && ! -L $ROOT_DIR/$entry ]] ||
    fail "entry point does not exist: $entry"
done < <(jq -c '.entryPoints | to_entries[] | .value' "$MANIFEST")

for kind_entry in 'bar:bar' 'bar-widget:barWidget' 'menu:menu' 'overlay:overlay' 'panel:panel' 'service:service'; do
  kind=${kind_entry%%:*}
  entry=${kind_entry##*:}
  if jq -e --arg kind "$kind" '.kinds | index($kind) != null' "$MANIFEST" >/dev/null; then
    jq -e --arg entry "$entry" '.entryPoints | has($entry)' "$MANIFEST" >/dev/null ||
      fail "kind $kind requires entryPoints.$entry"
  fi
done

link=$(find "$ROOT_DIR" -name .git -prune -o -type l -print -quit)
[[ -z $link ]] || fail "symlink is not allowed in a plugin checkout: $link"

if command -v omarchy-plugin-validate >/dev/null 2>&1; then
  omarchy-plugin-validate "$ROOT_DIR"
fi

qml_files=()
while IFS= read -r -d '' file; do
  qml_files+=("$file")
done < <(find "$ROOT_DIR" -name '*.qml' -type f -print0)
if ((${#qml_files[@]} > 0)); then
  if command -v qmllint >/dev/null 2>&1; then
    qml_import_root=$(mktemp -d "${TMPDIR:-/tmp}/itsy-calendar-qml.XXXXXX")
    qml_map_ready=true
    omarchy_shell_root="${OMARCHY_PATH:-/usr/share/omarchy}/shell"
    mkdir -p -- "$qml_import_root/qs"
    for module in Ui Commons; do
      module_source="$omarchy_shell_root/$module"
      if [[ -d $module_source ]]; then
        ln -s -- "$module_source" "$qml_import_root/qs/$module"
      else
        qml_map_ready=false
      fi
    done
    if [[ $qml_map_ready == false ]]; then
      printf '%s\n' 'validate-plugin: Omarchy qs.* QML modules unavailable; skipping qmllint with an explicit warning' >&2
    else
      # Qt's qmllint warning-level flags are not available in every Omarchy
      # image.  Pass them when supported so newer versions can demote missing
      # Omarchy qmltypes instead of turning a valid plugin into a hard error.
      qml_warning_options=()
      qmlint_help=$(qmllint --help-all 2>&1 || true)
      if grep -Fq -- '--import' <<<"$qmlint_help"; then
        qml_warning_options+=(--import info)
      fi
      if grep -Fq -- '--uncreatable-type' <<<"$qmlint_help"; then
        qml_warning_options+=(--uncreatable-type info)
      fi
      if grep -Fq -- '--unqualified' <<<"$qmlint_help"; then
        qml_warning_options+=(--unqualified info)
      fi

      qml_failed=0
      qml_skipped=0
      qml_output=$(mktemp "${TMPDIR:-/tmp}/itsy-calendar-qmllint.XXXXXX")
      qml_status=0
      qmllint -I "$qml_import_root" "${qml_warning_options[@]}" "${qml_files[@]}" >"$qml_output" 2>&1 || qml_status=$?
      if ((qml_status != 0)); then
        # A batch invocation gives the normal diagnostic in one pass.  Some
        # Qt/Omarchy combinations return silent 255 for only the file that
        # imports an unexposed qs.* qmltype, so classify those files separately
        # before deciding whether validation can continue truthfully.
        if [[ ! -s $qml_output && $qml_status == 255 ]]; then
          for file in "${qml_files[@]}"; do
            file_output=$(mktemp "${TMPDIR:-/tmp}/itsy-calendar-qmllint.XXXXXX")
            file_status=0
            qmllint -I "$qml_import_root" "${qml_warning_options[@]}" "$file" >"$file_output" 2>&1 || file_status=$?
            if ((file_status != 0)); then
              if [[ ! -s $file_output && $file_status == 255 ]] && grep -Eq '^import[[:space:]]+qs\.' "$file"; then
                qml_skipped=$((qml_skipped + 1))
              else
                cat "$file_output" >&2
                qml_failed=1
              fi
            fi
            rm -f -- "$file_output"
          done
        else
          cat "$qml_output" >&2
          qml_failed=1
        fi
      fi
      rm -f -- "$qml_output"
      if ((qml_skipped > 0)); then
        printf 'validate-plugin: qmllint skipped %d Omarchy-dependent file(s); qmltypes are not available to this qmllint\n' "$qml_skipped" >&2
      fi
      ((qml_failed == 0)) || fail 'qmllint rejected one or more QML files'
    fi
  else
    printf '%s\n' 'validate-plugin: qmllint unavailable; manifest and entry-point checks passed' >&2
  fi
fi

printf '%s\n' "plugin validation passed: $MANIFEST"
