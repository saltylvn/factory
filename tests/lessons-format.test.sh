#!/usr/bin/env bash
# Tests for scripts/lessons-format.sh with fixture lessons files. Usage: bash tests/lessons-format.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
lint="$here/scripts/lessons-format.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
# lessons <name> <entry lines...>: a lessons file with the real header and the given entries.
lessons() { local n="$1"; shift; { printf '# Lessons\nNewest first. Format: date — project — lesson — what I'"'"'ll do differently.\n\n'; printf '%s\n' "$@"; } > "$tmp/$n.md"; }
code_of() { set +e; bash "$lint" "$1" >"$tmp/out" 2>&1; local c=$?; set -e; echo "$c"; }

a='- 2026-12-08 — Factory — Tests that read the real clock break later — Inject the clock'
b='- 2026-12-06 — Factory — Lesson two — Do it differently (source: `agents/README.md`)'
c='- 2026-12-06 — scope — Same day is fine — Keep order'

# Valid: entries newest first (ties allowed); header-only file; the real playbook file.
lessons valid "$a" "$b" "$c"; t [ "$(code_of "$tmp/valid.md")" -eq 0 ]
lessons empty;                t [ "$(code_of "$tmp/empty.md")" -eq 0 ]
t [ "$(code_of "$here/playbook/lessons.md")" -eq 0 ]

# Wrong separator: hyphens or a double hyphen instead of " — ".
lessons sep1 '- 2026-12-08 - Factory - lesson - change'; t [ "$(code_of "$tmp/sep1.md")" -eq 1 ]
t grep -q 'line 4' "$tmp/out"
lessons sep2 '- 2026-12-08 — Factory -- lesson — change'; t [ "$(code_of "$tmp/sep2.md")" -eq 1 ]
lessons sep3 '- 2026-12-08—Factory—lesson—change';         t [ "$(code_of "$tmp/sep3.md")" -eq 1 ]

# Missing field: three fields, an empty field, or no date.
lessons miss1 '- 2026-12-08 — Factory — lesson only';  t [ "$(code_of "$tmp/miss1.md")" -eq 1 ]
lessons miss2 '- 2026-12-08 — Factory —   — change';   t [ "$(code_of "$tmp/miss2.md")" -eq 1 ]
lessons miss3 '- Factory — a — lesson — change';       t [ "$(code_of "$tmp/miss3.md")" -eq 1 ]
lessons many  '- 2026-12-08 — Factory — a — b — c';    t [ "$(code_of "$tmp/many.md")" -eq 1 ]

# Bad dates: not a real month/day, or not ISO.
lessons bad1 '- 2026-13-01 — Factory — lesson — change'; t [ "$(code_of "$tmp/bad1.md")" -eq 1 ]
lessons bad2 '- 12/08/2026 — Factory — lesson — change'; t [ "$(code_of "$tmp/bad2.md")" -eq 1 ]

# Out-of-order dates: an older entry above a newer one.
lessons order "$b" "$a"; t [ "$(code_of "$tmp/order.md")" -eq 1 ]
t grep -q 'newest first' "$tmp/out"

# Other bullet styles count as entries too, so they cannot slip past the check.
lessons star '* 2026-12-08 — Factory — lesson — change'; t [ "$(code_of "$tmp/star.md")" -eq 1 ]

# Usage errors.
t [ "$(code_of "$tmp/missing.md")" -eq 2 ]

echo "lessons-format: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
