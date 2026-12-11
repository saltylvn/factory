#!/usr/bin/env bash
# Tests for skills/reason/scripts/reason.sh (intervention reason lines). Usage: bash tests/reason.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
rs="$here/skills/reason/scripts/reason.sh"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
line() { bash "$rs" line "$@"; }
parse() { bash "$rs" parse <<<"$1" | jq -c .; }
# Error paths: run with stdin from $in, assert exit 2, empty stdout, and the stderr message (a fixed substring).
#   fails "<message>" <reason.sh args...>      in="<stdin>" fails ...      (a REASON_LIST prefix is inherited)
in=""
fails() {
  local want="$1"; shift; local out err rc ef; ef="$(mktemp)"
  set +e; out="$(bash "$rs" "$@" <<<"$in" 2>"$ef")"; rc=$?; set -e; err="$(cat "$ef")"; rm -f "$ef"
  if [ "$rc" -eq 2 ] && [ -z "$out" ] && [[ "$err" == "reason.sh: "*"$want"* ]]; then pass=$((pass+1))
  else echo "  FAIL: ${FUNCNAME[1]:-}: $* -> rc=$rc out=[$out] err=[$err], want [$want]"; fail=$((fail+1)); fi
}
pfails() { in="$2" fails "$1" parse; }
c() { jq -cn --arg b "$1" --arg a "${2:-2026-12-08T10:00:00.000Z}" '{body: $b, createdAt: $a}'; }
arr() { jq -cs .; }
slugs="missing-context stale-context ambiguous-scope failed-verification product-judgment deliberate-approval"

# line
test_valid_line()   { t [ "$(line GH-130 missing-context 'no repo doc for the API')" = "[Commander] Reason: missing-context · no repo doc for the API" ]; }
test_no_note()      { t [ "$(line GH-130 product-judgment)" = "[Commander] Reason: product-judgment" ]; }
test_blank_note()   { t [ "$(line GH-1 stale-context $' \n\t ')" = "[Commander] Reason: stale-context" ]; }
test_every_slug()   { local s; for s in $slugs; do t [ "$(line GH-2 "$s" x)" = "[Commander] Reason: $s · x" ]; done; }
test_unknown_slug() { fails "unknown reason slug" line GH-1 not-a-reason; }
test_unexplained_refused() { fails "unexplained is system-only" line GH-1 unexplained; }
test_slug_case()    { fails "unknown reason slug" line GH-1 Missing-Context; }
test_bad_ids()      { local i; for i in gh-1 GH- GH-1x 'GH-1; rm' '' GH1; do fails "bad ticket id" line "$i" missing-context; done; }
test_other_team_id() { t [ "$(line ENG-7 deliberate-approval)" = "[Commander] Reason: deliberate-approval" ]; }
test_missing_args() { fails "usage: reason.sh line" line GH-1; fails "usage: reason.sh line" line; }
test_extra_args()   { fails "usage: reason.sh line" line GH-1 missing-context a b; }
test_bad_command()  { fails "usage: reason.sh line" nope; fails "usage: reason.sh line"; fails "usage: reason.sh parse" parse extra; }
test_multiline_note() { t [ "$(line GH-1 ambiguous-scope $'two\nlines\r\n\tand  tabs')" = "[Commander] Reason: ambiguous-scope · two lines and tabs" ]; }
test_long_note() {
  local out; out="$(line GH-1 failed-verification "$(printf 'a%.0s' {1..300})")"
  t [ "$out" = "[Commander] Reason: failed-verification · $(printf 'a%.0s' {1..120})" ]
}
test_long_note_unicode() { # 120 characters, not bytes
  local out; out="$(line GH-1 failed-verification "$(printf 'é%.0s' {1..130})")"
  t [ "$out" = "[Commander] Reason: failed-verification · $(printf 'é%.0s' {1..120})" ]
}
test_truncate_no_trailing_space() { t [ "$(line GH-1 failed-verification "$(printf 'a%.0s' {1..119}) bcd")" = "[Commander] Reason: failed-verification · $(printf 'a%.0s' {1..119})" ]; }
test_control_chars() { t [ "$(line GH-1 missing-context "$(printf 'a\x01b\x1b[31mc\x7fd\xc2\x85e')")" = "[Commander] Reason: missing-context · ab[31mcde" ]; }
test_one_line_out()  { t [ "$(line GH-1 missing-context $'x\ny\nz' | wc -l | tr -d ' ')" = "1" ]; }
test_missing_list()  { REASON_LIST=/nonexistent fails "reason list not found: /nonexistent" line GH-1 missing-context; }
test_empty_list() {
  local f; f="$(mktemp)"; printf '%s\n' '# x' '## Reasons' 'nothing listed' > "$f"
  REASON_LIST="$f" fails "no slugs in $f" line GH-1 missing-context; rm -f "$f"
}
# The list file defines the slugs: only "## Reasons" items count, never the system-only one.
test_list_from_file() {
  local f; f="$(mktemp)"; printf '%s\n' '# x' '## Reasons' '- `only-one` — the one' '## System only' '- `sys-only` — not given' > "$f"
  local a; a="$(REASON_LIST="$f" bash "$rs" line GH-1 only-one)"
  t [ "$a" = "[Commander] Reason: only-one" ]
  REASON_LIST="$f" fails "unknown reason slug" line GH-1 sys-only; rm -f "$f"
}
# A list that wrongly puts `unexplained` under "## Reasons": line still refuses it and parse still drops it.
# Each assertion fails if its guard (the explicit check in `line`, the grep -vx on the slug list) is removed.
test_unexplained_planted_in_list() {
  local f; f="$(mktemp)"; printf '%s\n' '# x' '## Reasons' '- `missing-context` — m' '- `unexplained` — planted' > "$f"
  REASON_LIST="$f" fails "unexplained is system-only" line GH-1 unexplained
  t [ "$(REASON_LIST="$f" bash "$rs" parse <<<"$( { c '[Commander] Reason: unexplained'; c '[Commander] Reason: missing-context'; } | arr)" | jq -c '[.[].slug]')" = '["missing-context"]' ]
  rm -f "$f"
}

# parse
test_parse_valid() {
  t [ "$(parse "$( { c '[Commander] Reason: missing-context · the doc was gone' 2026-12-08T10:00:00.000Z
                     c '[Commander] Reason: deliberate-approval' 2026-12-08T11:00:00.000Z; } | arr)")" \
      = '[{"at":"2026-12-08T10:00:00.000Z","slug":"missing-context"},{"at":"2026-12-08T11:00:00.000Z","slug":"deliberate-approval"}]' ]
}
test_parse_every_slug() { local s; for s in $slugs; do t [ "$(parse "$(c "[Commander] Reason: $s" | arr)" | jq -r '.[0].slug')" = "$s" ]; done; }
test_parse_roundtrip()  { t [ "$(parse "$(c "$(line GH-1 stale-context $'a\nb')" | arr)" | jq -r '.[0].slug')" = "stale-context" ]; }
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
J="input must be a JSON array of {body, createdAt}"
test_parse_bad_json()   { pfails "$J" 'nope'; pfails "$J" '[{"body":'; pfails "empty input" ''; pfails "empty input" $' \n\t'; }
test_parse_not_array()  { pfails "$J" '{"body":"[Commander] Reason: missing-context","createdAt":"x"}'; }
test_parse_bad_items()  { pfails "$J" '[{"body":1,"createdAt":"x"}]'; pfails "$J" '[{"body":"a"}]'; pfails "$J" '["a"]'; }

# The skill: the comment is the one line reason.sh built, posted once with the queue writer (inline, so the Commander's
# session runs it); nothing else changes; no Linear tool or id is left.
skill="$here/skills/reason/SKILL.md"
test_skill_posts_through_the_writer() {
  t grep -qF 'queue-github-write.sh comment GH-' "$skill"; t grep -qF 'queue: write' "$skill"; t grep -qF 'agent-comms.md' "$skill"
  t grep -qF 'kill-switch.sh check' "$skill"; t grep -qF 'reason.sh line GH-N' "$skill"
  ! grep -qE 'mcp__8f1e[b]f74|save_[c]omment|save_[d]ocument|get_[i]ssue|list_[i]ssues|OPS-[0-9N]|SLTY-' "$skill" || t false
  t grep -qE '^disallowed-tools:.*Bash\(git push:\*\)' "$skill"
}
# `trail` prints exactly what `parse` reads: [{body, createdAt}], oldest first.
test_parse_reads_the_trail_shape() {
  t [ "$(parse '[{"body":"[Commander] Reason: missing-context","createdAt":"2026-12-10T10:00:00Z"}]' | jq -r '.[0].slug')" = "missing-context" ]
}

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "reason: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
