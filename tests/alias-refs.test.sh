#!/usr/bin/env bash
# Tests for scripts/alias-refs.sh: no skill or agent file calls a deprecated alias
# (stand-down.sh, /sitrep) outside the alias folders. Usage: bash tests/alias-refs.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
lint="$here/scripts/alias-refs.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
code_of() { set +e; bash "$lint" "$@" >"$tmp/out" 2>&1; local c=$?; set -e; echo "$c"; }
# repo <name>: a fixture git repo with the two alias folders, which may name themselves.
repo() {
  local r="$tmp/$1"; mkdir -p "$r/agents" "$r/skills/sitrep" "$r/skills/stand-down/scripts" "$r/skills/ok"
  printf '# /sitrep (deprecated alias)\n' > "$r/skills/sitrep/SKILL.md"
  printf 'echo "stand-down.sh is deprecated" >&2\n' > "$r/skills/stand-down/scripts/stand-down.sh"
  printf 'Run `bash ~/Builder/skills/kill-switch/scripts/kill-switch.sh check`. See skills/sitrep for the alias.\n' > "$r/skills/ok/SKILL.md"
  printf 'Use for /status-report.\n' > "$r/agents/a.md"
  git -C "$r" init -q; git -C "$r" add -A
}
track() { git -C "$tmp/$1" add -A; }

repo clean; t [ "$(code_of "$tmp/clean")" -eq 0 ]

# The real repo passes.
t [ "$(code_of "$here")" -eq 0 ]

repo agentsitrep; printf 'Use for /status-report (/sitrep is its alias).\n' > "$tmp/agentsitrep/agents/a.md"; track agentsitrep
t [ "$(code_of "$tmp/agentsitrep")" -eq 1 ]; t grep -q 'agents/a.md:1' "$tmp/out"

repo teamstanddown; printf 'Run `bash ~/Builder/skills/stand-down/scripts/stand-down.sh check`.\n' > "$tmp/teamstanddown/skills/ok/team.md"; track teamstanddown
t [ "$(code_of "$tmp/teamstanddown")" -eq 1 ]; t grep -q 'skills/ok/team.md:1' "$tmp/out"

repo readme; printf -- '- `/sitrep`: old name.\n' > "$tmp/readme/skills/README.md"; track readme
t [ "$(code_of "$tmp/readme")" -eq 1 ]

# Untracked files are ignored (the check covers tracked files only).
repo untracked; printf '/sitrep\n' > "$tmp/untracked/agents/scratch.md"
t [ "$(code_of "$tmp/untracked")" -eq 0 ]

# Bad input: not a git repo.
mkdir -p "$tmp/plain"; t [ "$(code_of "$tmp/plain")" -eq 2 ]

echo "alias-refs: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
