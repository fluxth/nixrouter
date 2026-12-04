#!/usr/bin/env bash
set -euo pipefail

BASE_DIR=$(realpath "${1:?base checkout dir required}")
OUT=${2:?output file required}
MAX_BYTES=60000

QA_CONFIG='{ allowAliases = false; allowUnfree = true; }'

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

nixpkgs_src() {
  nix eval --raw --impure --expr "(builtins.getFlake \"path:$1\").inputs.nixpkgs.outPath"
}

nixpkgs_rev() {
  jq -r '.nodes[.nodes.root.inputs.nixpkgs].locked.rev' "$1/flake.lock"
}

all_versions() {
  nix-env -f "$1" -qa --json --arg config "$QA_CONFIG" --arg overlays '[]' | jq 'map_values(.version)'
}

old_rev=$(nixpkgs_rev "$BASE_DIR")
new_rev=$(nixpkgs_rev "$PWD")

all_versions "$(nixpkgs_src "$BASE_DIR")" >"$tmp/old.json"
all_versions "$(nixpkgs_src "$PWD")" >"$tmp/new.json"

jq -n --slurpfile a "$tmp/old.json" --slurpfile b "$tmp/new.json" '
  $a[0] as $o | $b[0] as $n | [
    [ ($o | keys[]), ($n | keys[]) ] | unique[] | select($o[.] != $n[.]) | { attr: ., old: ($o[.] // "-"), new: ($n[.] // "-") }
  ]
' >"$tmp/changes.json"

total=$(jq length "$tmp/changes.json")

{
  echo "## Nix flake.lock update"
  echo
  echo "**nixpkgs:** \`${old_rev}\` -> \`${new_rev}\` ([compare](https://github.com/NixOS/nixpkgs/compare/${old_rev}...${new_rev}))"
  echo
  echo "${total} package version change(s)."
  echo
  echo "| Package | Old | New |"
  echo "|---|---|---|"
  jq -r '.[] | "| \(.attr) | \(.old) | \(.new) |"' "$tmp/changes.json"
  echo
} >"$OUT"

if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
  cat "$OUT" >>"$GITHUB_STEP_SUMMARY"
fi

if [[ $(wc -c <"$OUT") -gt $MAX_BYTES ]]; then
  head -c "$MAX_BYTES" "$OUT" | sed '$d' >"$tmp/trunc.md"
  mv "$tmp/trunc.md" "$OUT"
  printf '\n\n**Truncated.**\n' >>"$OUT"
fi
