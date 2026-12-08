#!/usr/bin/env bash
# Tests for scripts/lint-frontmatter.sh with fixture skill and agent files. Usage: bash tests/frontmatter.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
lint="$here/scripts/lint-frontmatter.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
# root <name>: an empty fixture repo with agents/ and skills/.
root() { mkdir -p "$tmp/$1/agents" "$tmp/$1/skills"; }
agent() { printf '%s\n' "$3" > "$tmp/$1/agents/$2.md"; }
skill() { mkdir -p "$tmp/$1/skills/$2"; printf '%s\n' "$3" > "$tmp/$1/skills/$2/SKILL.md"; }
code_of() { set +e; bash "$lint" "$@" >"$tmp/out" 2>&1; local c=$?; set -e; echo "$c"; }

ok_agent=$'---\nname: a\ndescription: "Agent A. Read-only: reports."\ntools: Bash, Read\nhooks:\n  PreToolUse:\n    - matcher: "Bash"\n---\nBody: colons here are fine.'
ok_skill=$'---\nname: s\ndescription: Plain text with no colon-space, ~/paths and (parens).\nmetadata:\n  team: special-ops\n  exempt-from-kill-switch-check: "true"\n---\nBody.'

# Valid: quoted colons, nested maps, colons in the body; a README without frontmatter is ignored.
root good; agent good a "$ok_agent"; skill good s "$ok_skill"; printf '# Agents\n' > "$tmp/good/agents/README.md"
t [ "$(code_of --heuristic-only "$tmp/good")" -eq 0 ]
t [ "$(code_of "$tmp/good")" -eq 0 ]

# The real repo passes (agents/overwatch.md was the known failure, OPS-153).
t [ "$(code_of "$here")" -eq 0 ]

# Unquoted ': ' inside a description (the old overwatch.md bug) fails, with file and line.
root colon; agent colon a $'---\nname: a\ndescription: Overwatch. Read-only: reports.\n---'
t [ "$(code_of --heuristic-only "$tmp/colon")" -eq 1 ]; t grep -q 'agents/a.md:3' "$tmp/out"
t [ "$(code_of "$tmp/colon")" -eq 1 ]

# Same in a nested skill key, and a plain value ending in ':' (YAML reads a mapping).
root nested; skill nested s $'---\nname: s\nmetadata:\n  team: special-ops: x\n---'
t [ "$(code_of --heuristic-only "$tmp/nested")" -eq 1 ]; t grep -q 'skills/s/SKILL.md:4' "$tmp/out"
root trailing; skill trailing s $'---\nname: s\ndescription: Ends with a colon:\n---'
t [ "$(code_of --heuristic-only "$tmp/trailing")" -eq 1 ]

# Missing or unterminated frontmatter fails.
root none; skill none s 'No frontmatter.'
t [ "$(code_of --heuristic-only "$tmp/none")" -eq 1 ]; t grep -q 'no frontmatter' "$tmp/out"
root open; skill open s $'---\nname: s\ndescription: never closed'
t [ "$(code_of --heuristic-only "$tmp/open")" -eq 1 ]

# Strict parser (Ruby Psych, preinstalled on macOS and GitHub's Ubuntu runners) catches what
# the heuristic cannot, e.g. a bad indent. Skipped only when ruby is absent.
if command -v ruby >/dev/null 2>&1; then
  root indent; skill indent s $'---\nname: s\nmetadata:\n  team: special-ops\n linear: none\n---'
  t [ "$(code_of "$tmp/indent")" -eq 1 ]; t grep -q 'skills/s/SKILL.md' "$tmp/out"
fi

# Without ruby: a notice on stderr and heuristic-only results; with CI=true it fails (exit 2).
mkdir -p "$tmp/noruby"; ln -s "$(command -v awk)" "$tmp/noruby/awk"
bash_bin="$(command -v bash)"
noruby() { set +e; env -i PATH="$tmp/noruby" ${1:+CI="$1"} "$bash_bin" "$lint" "$tmp/good" >"$tmp/out" 2>"$tmp/err"; local c=$?; set -e; echo "$c"; }
t [ "$(noruby)" -eq 0 ]; t grep -qi 'ruby not found' "$tmp/err"
t [ "$(noruby false)" -eq 0 ]
t [ "$(noruby true)" -eq 2 ]; t grep -qi 'ruby not found' "$tmp/err"

# Bad input: missing dir.
t [ "$(code_of "$tmp/nope")" -eq 2 ]

echo "frontmatter: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
