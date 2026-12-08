#!/usr/bin/env bash
# Checks that every agents/*.md and skills/*/SKILL.md frontmatter is valid strict YAML.
# Two layers: a portable heuristic (an unquoted ': ' or trailing ':' in a plain scalar, which a
# strict parser reads as a mapping), then Ruby's Psych parser when ruby is on PATH (preinstalled
# on macOS and GitHub's Ubuntu runners; nothing to install). agents/README.md has no frontmatter.
# Without ruby it prints a notice on stderr and runs the heuristic only; with CI=true it fails.
# Usage: lint-frontmatter.sh [--heuristic-only] [root]   Exit: 0 ok · 1 violations · 2 bad input or no ruby in CI
set -euo pipefail
strict=1
if [[ "${1:-}" == "--heuristic-only" ]]; then strict=0; shift; fi
root="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
[[ -d "$root/agents" && -d "$root/skills" ]] || { echo "agents/ or skills/ not found under: $root" >&2; exit 2; }
if [[ $strict -eq 1 ]] && ! command -v ruby >/dev/null 2>&1; then
  # CI must run the strict parser; locally, fall back to the heuristic but say so.
  if [[ "${CI:-}" == "true" ]]; then echo "ruby not found: strict YAML check required when CI=true" >&2; exit 2; fi
  echo "notice: ruby not found; heuristic frontmatter check only" >&2
  strict=0
fi
fail=0
shopt -s nullglob
for f in "$root"/agents/*.md "$root"/skills/*/SKILL.md; do
  rel="${f#"$root"/}"
  [[ "$rel" == agents/README.md ]] && continue
  # Frontmatter: line 1 is '---', up to the next '---'. Exit 3 = none, 4 = never closed.
  set +e
  fm="$(awk 'NR==1 { if ($0 != "---") exit 3; open=1; next } $0 == "---" { closed=1; exit } { print } END { if (!open) exit 3; if (!closed) exit 4 }' "$f")"
  rc=$?
  set -e
  if [[ $rc -eq 3 ]]; then echo "  no frontmatter: $rel"; fail=1; continue; fi
  if [[ $rc -ne 0 ]]; then echo "  frontmatter never closed: $rel"; fail=1; continue; fi
  # Heuristic: a 'key: value' line whose unquoted plain value holds ': ' or ends with ':'.
  bad="$(printf '%s\n' "$fm" | awk -v rel="$rel" '
    match($0, /^[ ]*(- )?[A-Za-z0-9_-]+:[ ]+/) {
      v = substr($0, RLENGTH + 1)
      if (v ~ /^["'"'"'[{|>&*!]/) next
      if (index(v, ": ") || v ~ /:$/) printf "  unquoted \": \" in a frontmatter value (quote it): %s:%d\n", rel, NR + 1
    }')"
  if [[ -n "$bad" ]]; then echo "$bad"; fail=1; fi
  if [[ $strict -eq 1 ]]; then
    if ! err="$(printf '%s\n' "$fm" | ruby -ryaml -e 'd = YAML.safe_load($stdin.read); exit(d.is_a?(Hash) ? 0 : 1)' 2>&1)"; then
      echo "  invalid YAML frontmatter: $rel: ${err:-not a mapping}" | head -2; fail=1
    fi
  fi
done
exit "$fail"
