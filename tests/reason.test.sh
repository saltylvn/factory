#!/usr/bin/env bash
# Tests for skills/reason/scripts/reason.sh (intervention reason lines). Usage: bash tests/reason.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
rs="$here/skills/reason/scripts/reason.sh"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
line() { bash "$rs" line "$@"; }
code() { set +e; bash "$rs" "$@" >/dev/null 2>&1; c=$?; set -e; echo "$c"; }
parse() { bash "$rs" parse <<<"$1" | jq -c .; }
pcode() { set +e; bash "$rs" parse <<<"$1" >/dev/null 2>&1; c=$?; set -e; echo "$c"; }
c() { jq -cn --arg b "$1" --arg a "${2:-2026-12-08T10:00:00.000Z}" '{body: $b, createdAt: $a}'; }
arr() { jq -cs .; }
slugs="missing-context stale-context ambiguous-scope failed-verification product-judgment deliberate-approval"

# line
test_valid_line()   { t [ "$(line OPS-130 missing-context 'no repo doc for the API')" = "[Commander] Reason: missing-context · no repo doc for the API" ]; }
test_no_note()      { t [ "$(line OPS-130 product-judgment)" = "[Commander] Reason: product-judgment" ]; }
test_blank_note()   { t [ "$(line OPS-1 stale-context $' \n\t ')" = "[Commander] Reason: stale-context" ]; }
test_every_slug()   { local s; for s in $slugs; do t [ "$(line OPS-2 "$s" x)" = "[Commander] Reason: $s · x" ]; done; }
test_unknown_slug() { t [ "$(code line OPS-1 not-a-reason)" -eq 2 ]; }
test_unexplained_refused() { t [ "$(code line OPS-1 unexplained)" -eq 2 ]; }
test_slug_case()    { t [ "$(code line OPS-1 Missing-Context)" -eq 2 ]; }
test_bad_ids()      { local i; for i in ops-1 OPS- OPS-1x 'OPS-1; rm' '' OPS1; do t [ "$(code line "$i" missing-context)" -eq 2 ]; done; }
test_other_team_id() { t [ "$(line ENG-7 deliberate-approval)" = "[Commander] Reason: deliberate-approval" ]; }
test_missing_args() { t [ "$(code line OPS-1)" -eq 2 ]; t [ "$(code line)" -eq 2 ]; }
test_extra_args()   { t [ "$(code line OPS-1 missing-context a b)" -eq 2 ]; }
test_bad_command()  { t [ "$(code nope)" -eq 2 ]; t [ "$(code)" -eq 2 ]; }
test_multiline_note() { t [ "$(line OPS-1 ambiguous-scope $'two\nlines\r\n\tand  tabs')" = "[Commander] Reason: ambiguous-scope · two lines and tabs" ]; }
test_long_note() {
  local out; out="$(line OPS-1 failed-verification "$(printf 'a%.0s' {1..300})")"
  t [ "$out" = "[Commander] Reason: failed-verification · $(printf 'a%.0s' {1..120})" ]
}
test_long_note_unicode() { # 120 characters, not bytes
  local out; out="$(line OPS-1 failed-verification "$(printf 'é%.0s' {1..130})")"
  t [ "$out" = "[Commander] Reason: failed-verification · $(printf 'é%.0s' {1..120})" ]
}
test_truncate_no_trailing_space() { t [ "$(line OPS-1 failed-verification "$(printf 'a%.0s' {1..119}) bcd")" = "[Commander] Reason: failed-verification · $(printf 'a%.0s' {1..119})" ]; }
test_control_chars() { t [ "$(line OPS-1 missing-context "$(printf 'a\x01b\x1b[31mc\x7fd\xc2\x85e')")" = "[Commander] Reason: missing-context · ab[31mcde" ]; }
test_one_line_out()  { t [ "$(line OPS-1 missing-context $'x\ny\nz' | wc -l | tr -d ' ')" = "1" ]; }
test_missing_list()  { set +e; REASON_LIST=/nonexistent bash "$rs" line OPS-1 missing-context >/dev/null 2>&1; local c=$?; set -e; t [ "$c" -eq 2 ]; }
# The list file defines the slugs: only "## Reasons" items count, never the system-only one.
test_list_from_file() {
  local f; f="$(mktemp)"; printf '%s\n' '# x' '## Reasons' '- `only-one` — the one' '## System only' '- `sys-only` — not given' > "$f"
  local a b; a="$(REASON_LIST="$f" bash "$rs" line OPS-1 only-one)"
  set +e; REASON_LIST="$f" bash "$rs" line OPS-1 sys-only >/dev/null 2>&1; b=$?; set -e
  rm -f "$f"; t [ "$a" = "[Commander] Reason: only-one" ]; t [ "$b" -eq 2 ]
}

# parse
test_parse_valid() {
  t [ "$(parse "$( { c '[Commander] Reason: missing-context · the doc was gone' 2026-12-08T10:00:00.000Z
                     c '[Commander] Reason: deliberate-approval' 2026-12-08T11:00:00.000Z; } | arr)")" \
      = '[{"at":"2026-12-08T10:00:00.000Z","slug":"missing-context"},{"at":"2026-12-08T11:00:00.000Z","slug":"deliberate-approval"}]' ]
}
test_parse_every_slug() { local s; for s in $slugs; do t [ "$(parse "$(c "[Commander] Reason: $s" | arr)" | jq -r '.[0].slug')" = "$s" ]; done; }
test_parse_roundtrip()  { t [ "$(parse "$(c "$(line OPS-1 stale-context $'a\nb')" | arr)" | jq -r '.[0].slug')" = "stale-context" ]; }
test_parse_ignores() {
  t [ "$(parse "$( { c 'I think [Commander] Reason: product-judgment · quoted'
                     c '> [Commander] Reason: product-judgment'
                     c ' [Commander] Reason: product-judgment'
                     c $'[Breacher] Started.\n[Commander] Reason: product-judgment'
                     c '[Commander] Reason: unexplained'
                     c '[Commander] Reason: made-up'
                     c '[Commander] Reason: missing-contextual · prefix of a slug'
                     c '[Commander] reason: missing-context'
                     c '[Sentinel] Round 1/3 · APPROVE'; } | arr)")" = '[]' ]
}
test_parse_note_newline() { t [ "$(parse "$(c $'[Commander] Reason: ambiguous-scope\nmore text' | arr)" | jq -r '.[0].slug')" = "ambiguous-scope" ]; }
test_parse_empty()      { t [ "$(parse '[]')" = '[]' ]; }
test_parse_bad_json()   { t [ "$(pcode 'nope')" -eq 2 ]; t [ "$(pcode '[{"body":')" -eq 2 ]; t [ "$(pcode '')" -eq 2 ]; }
test_parse_not_array()  { t [ "$(pcode '{"body":"[Commander] Reason: missing-context","createdAt":"x"}')" -eq 2 ]; }
test_parse_bad_items()  { t [ "$(pcode '[{"body":1,"createdAt":"x"}]')" -eq 2 ]; t [ "$(pcode '[{"body":"a"}]')" -eq 2 ]; t [ "$(pcode '["a"]')" -eq 2 ]; }

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "reason: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
