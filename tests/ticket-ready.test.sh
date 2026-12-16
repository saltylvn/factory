#!/usr/bin/env bash
# Tests for scripts/ticket-ready.sh (GH-230). Usage: bash tests/ticket-ready.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
s="$here/scripts/ticket-ready.sh"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/ticket-ready.XXXXXX")"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
code_of() { set +e; jq -n --arg d "$1" '{id: "GH-1", title: "x", description: $d}' | bash "$s" >"$tmp/out" 2>&1; local c=$?; set -e; echo "$c"; }
has() { grep -qF -- "$1" "$tmp/out"; }
AC=$'**Acceptance criteria**\n- [ ] it works'
AREA='**Area:** `scripts/a.sh`, `tests/a.test.sh`'
CTX='**Context:** the widget reads one file and fails closed.'

t [ "$(code_of "$AC"$'\n\n'"$AREA"$'\n\n'"$CTX")" -eq 0 ]; t has READY
# Each gap is named; all three at once give three lines.
t [ "$(code_of "$AREA"$'\n\n'"$CTX")" -eq 1 ]; t has 'no Acceptance criteria'
t [ "$(code_of $'**Acceptance criteria**\n\n**Area:** `a`\n'"$CTX")" -eq 1 ]; t has 'no Acceptance criteria'
t [ "$(code_of "$AC"$'\n\n'"$CTX")" -eq 1 ]; t has 'no **Area:** line'
t [ "$(code_of "$AC"$'\n\n**Area:** the scripts folder\n\n'"$CTX")" -eq 1 ]; t has 'names no backticked repo path'
t [ "$(code_of "$AC"$'\n\n**Area:** `/etc/passwd`\n\n'"$CTX")" -eq 1 ]; t has 'names no backticked repo path'
t [ "$(code_of "$AC"$'\n\n**Area:** `../x.sh`\n\n'"$CTX")" -eq 1 ]
t [ "$(code_of "$AC"$'\n\n'"$AREA")" -eq 1 ]; t has 'no **Context:** paragraph'
t [ "$(code_of "$AC"$'\n\n'"$AREA"$'\n\n**Context:**\n')" -eq 1 ]; t has 'paragraph is empty'
long="**Context:** $(printf 'word %.0s' $(seq 151))"
t [ "$(code_of "$AC"$'\n\n'"$AREA"$'\n\n'"$long")" -eq 1 ]; t has '151 words, over 150'
ok150="**Context:** $(printf 'word %.0s' $(seq 149))"
t [ "$(code_of "$AC"$'\n\n'"$AREA"$'\n\n'"$ok150")" -eq 0 ]
t [ "$(code_of 'nothing here')" -eq 1 ]; t [ "$(grep -c '^- ' "$tmp/out")" -eq 3 ]
# A multi-line Context counts until the blank line; CRLF from GitHub's editor is fine.
t [ "$(code_of "$AC"$'\r\n\r\n'"$AREA"$'\r\n\r\n**Context:** one\r\ntwo\r\n\r\nafter')" -eq 0 ]
# Usage and input errors.
set +e; bash "$s" a b >/dev/null 2>&1; c=$?; set -e; t [ "$c" -eq 2 ]
set +e; bash "$s" "$tmp/missing.json" >/dev/null 2>&1; c=$?; set -e; t [ "$c" -eq 2 ]
set +e; echo 'not json' | bash "$s" >/dev/null 2>&1; c=$?; set -e; t [ "$c" -eq 2 ]
set +e; echo '{"id": "GH-1"}' | bash "$s" >/dev/null 2>&1; c=$?; set -e; t [ "$c" -eq 2 ]
jq -n --arg d "$AC"$'\n\n'"$AREA"$'\n\n'"$CTX" '{description: $d}' > "$tmp/t.json"
set +e; bash "$s" "$tmp/t.json" >/dev/null 2>&1; c=$?; set -e; t [ "$c" -eq 0 ]

echo "ticket-ready: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
