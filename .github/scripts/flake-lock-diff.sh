#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C.UTF-8

ATTR=nixosConfigurations.nixrouter.config.system.build.toplevel
MAX_BYTES=64000

base_ref=origin/main
comment=
amend=false
branch=

while [[ $# -gt 0 ]]; do
  case $1 in
    --base) base_ref=${2:?--base needs a ref}; shift 2 ;;
    --comment) comment=$(realpath -m "${2:?--comment needs a file}"); shift 2 ;;
    --amend) amend=true; shift ;;
    --push) branch=${2:?--push needs a branch}; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

cd "$(git rev-parse --show-toplevel)"

tmp=$(mktemp -d)
cleanup() {
  git worktree remove --force "$tmp/base" 2>/dev/null || true
  rm -rf "$tmp"
}
trap cleanup EXIT

base=$(git merge-base "$base_ref" HEAD)
git worktree add --quiet --detach "$tmp/base" "$base"

nix_cmd() {
  nix --extra-experimental-features 'nix-command flakes' "$@"
}

system_path() {
  nix_cmd build --no-link --print-out-paths "$1#$ATTR"
}

format_packages() {
  sed -E 's/\x1b\[[0-9;]*m//g; s/, [+-]?[0-9.]+ [KMGTPE]iB$//' |
    awk -F': ' '
      !/ → / { next }
      {
        split($2, v, " → ")
        old = v[1]; new = v[2]
        if ((old == "∅" || old == "ε") && (new == "∅" || new == "ε")) next
        if (old == "∅") print $1 ": added -> " new
        else if (new == "∅") print $1 ": " old " -> deleted"
        else print $1 ": " old " -> " new
      }'
}

old=$(system_path "$tmp/base")
new=$(system_path "$PWD")

nix_cmd store diff-closures "$old" "$new" | format_packages >"$tmp/changes.txt"

cat "$tmp/changes.txt"

write_comment() {
  printf '## Nix flake.lock update\n\n```text\n'
  cat "$tmp/changes.txt"
  printf '```\n'
}

if [[ -n $comment ]]; then
  write_comment >"$comment"
  if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
    cat "$comment" >>"$GITHUB_STEP_SUMMARY"
  fi
  if [[ $(wc -c <"$comment") -gt $MAX_BYTES ]]; then
    {
      head -c "$((MAX_BYTES - 1000))" "$comment" | sed '$d'
      printf '```\n\n**Truncated.**\n'
    } >"$tmp/short.md"
    cp "$tmp/short.md" "$comment"
  fi
fi

if [[ -n $branch ]]; then
  if [[ $branch != renovate/* ]]; then
    echo "not a renovate branch, commit left alone" >&2
    exit 0
  fi
  amend=true
fi

[[ $amend == true ]] || exit 0

if [[ $(git rev-list --count "$base..HEAD") != 1 ]]; then
  echo "expected exactly one commit on top of $base_ref, commit left alone" >&2
  exit 0
fi

if ! git diff --quiet HEAD; then
  echo "tracked files have uncommitted changes, refusing to amend" >&2
  exit 1
fi

{ git log -1 --format=%s; echo; cat "$tmp/changes.txt"; } >"$tmp/msg.txt"

if [[ $(git log -1 --format=%B | git stripspace) == $(git stripspace <"$tmp/msg.txt") ]]; then
  echo "commit message already up to date" >&2
  exit 0
fi

before=$(git rev-parse HEAD)
git commit --quiet --amend --cleanup=whitespace -F "$tmp/msg.txt"

if [[ -n $branch ]]; then
  git push --force-with-lease="$branch:$before" origin "HEAD:refs/heads/$branch"
fi
