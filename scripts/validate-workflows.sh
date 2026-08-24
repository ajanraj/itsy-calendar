#!/usr/bin/env bash

set -euo pipefail
IFS=$'\n\t'

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
ROOT_DIR=${1:-"$SCRIPT_DIR/.."}
WORKFLOW_DIR="$ROOT_DIR/.github/workflows"

fail() {
  printf 'validate-workflows: %s\n' "$*" >&2
  exit 1
}

[[ -d $WORKFLOW_DIR && ! -L $WORKFLOW_DIR ]] || fail "workflow directory not found at $WORKFLOW_DIR"
command -v ruby >/dev/null 2>&1 || fail 'ruby is required for structural YAML validation'

workflow_files=()
while IFS= read -r -d '' workflow_file; do
  workflow_files+=("$workflow_file")
done < <(find "$WORKFLOW_DIR" -type f \( -name '*.yml' -o -name '*.yaml' \) -print0)

((${#workflow_files[@]} > 0)) || fail "no workflow files found in $WORKFLOW_DIR"

ruby - "$ROOT_DIR" "${workflow_files[@]}" <<'RUBY'
require "psych"

root_dir, *workflow_files = ARGV
approved = %w[
  actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1
  dtolnay/rust-toolchain@032958afbdc797a9164d3bc0b56325c1308924a5
  taiki-e/install-action@6cd13508893c0e7eab5f273c2575d3859bd7229a
  actions/upload-artifact@043fb46d1a93c77aae656e7c1c64a875d1fc6a0a
  actions/download-artifact@3e5f45b2cfb9172054b4087a40e8e0b5a5461e7c
  actions/attest@1e69f48acb82d1966a394da916b4c1698aa569d6
].freeze

references = []
walk = lambda do |node, file|
  if node.is_a?(Psych::Nodes::Mapping)
    node.children.each_slice(2) do |key, value|
      if key.is_a?(Psych::Nodes::Scalar) && key.value == "uses"
        reference = value.is_a?(Psych::Nodes::Scalar) ? value.value : ""
        references << [file, value.start_line + 1, reference]
      end
      walk.call(value, file)
    end
  elsif node.respond_to?(:children) && node.children
    node.children.each { |child| walk.call(child, file) }
  end
end

begin
  workflow_files.each do |file|
    stream = Psych.parse_stream(File.read(file), filename: file)
    walk.call(stream, file)
  end
rescue Psych::SyntaxError => error
  warn "#{error.file}:#{error.line}: invalid workflow YAML: #{error.problem}"
  exit 1
end

invalid = 0
references.each do |file, line, reference|
  relative = file.delete_prefix("#{root_dir}/")
  unless reference.match?(%r{\A[[:alnum:]_.-]+/[[:alnum:]_.-]+(?:/[[:alnum:]_.-]+)*@[[:xdigit:]]{40}\z})
    warn "#{relative}:#{line}: uses must pin an owner/repository ref to a 40-character commit SHA (found #{reference.empty? ? "<empty>" : reference})"
    invalid += 1
    next
  end
  next if approved.include?(reference)

  warn "#{relative}:#{line}: action reference is not in the approved immutable allowlist (found #{reference})"
  invalid += 1
end

if invalid.positive?
  warn "validate-workflows: #{invalid} mutable, malformed, or unapproved action reference(s) found"
  exit 1
end

puts "workflow action pin validation passed: #{workflow_files.length} workflow file(s), #{references.length} action reference(s)"
RUBY
