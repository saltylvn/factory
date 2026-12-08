#!/usr/bin/env bash
# Tests for the eval budget lane (OPS-110): caps.sh eval and budget.sh eval-check | eval-log | eval-issue.
# Usage: bash tests/eval-budget.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
cs="$here/skills/dispatch/scripts/caps.sh"; bs="$here/skills/dispatch/scripts/budget.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
NOW=2026-12-08T09:00:00-0700
P='[Overwatch] Eval run '

# --- caps.sh eval: run_sentinel run_breacher daily_cases daily_breacher ---
ec() { FACTORY_ROOT="$tmp" DISPATCH_NOW="$NOW" bash "$cs" eval 2>/dev/null; }
env_() { mkdir -p "$tmp/ops"; printf '%s\n' "$@" > "$tmp/ops/sprint.env"; }
test_caps_defaults()        { rm -rf "$tmp/ops"; t [ "$(ec)" = "15 3 30 3" ]; }
test_caps_no_eval_keys()    { env_ SPRINT_UNTIL=2026-12-14 DAILY_BREACHER=20; t [ "$(ec)" = "15 3 30 3" ]; }
test_caps_overrides()       { env_ EVAL_RUN_SENTINEL=5 EVAL_RUN_BREACHER=1 EVAL_DAILY_CASES=10 EVAL_DAILY_BREACHER=2; t [ "$(ec)" = "5 1 10 2" ]; }
test_caps_partial_override(){ env_ EVAL_DAILY_CASES=12; t [ "$(ec)" = "15 3 12 3" ]; }
test_caps_clamped()         { env_ EVAL_RUN_SENTINEL=99 EVAL_RUN_BREACHER=9 EVAL_DAILY_CASES=999 EVAL_DAILY_BREACHER=50; t [ "$(ec)" = "20 3 40 5" ]; }
test_caps_last_key_wins()   { env_ EVAL_RUN_SENTINEL=4 EVAL_RUN_SENTINEL=6; t [ "$(ec)" = "6 3 30 3" ]; }
test_caps_leading_zero()    { env_ EVAL_RUN_SENTINEL=08; t [ "$(ec)" = "8 3 30 3" ]; }
test_caps_malformed_defaults() {
  for bad in EVAL_RUN_SENTINEL=lots EVAL_DAILY_CASES=-1 EVAL_DAILY_CASES=1.5 EVAL_RUN_BREACHER= EVAL_DAILY_BREACHER=1e3 \
    EVAL_DAILY_CASES=99999999999999999999; do
    env_ EVAL_RUN_SENTINEL=5 "$bad"; t [ "$(ec)" = "15 3 30 3" ]; done; }
test_caps_never_sourced()   { env_ 'EVAL_RUN_SENTINEL=$(touch '"$tmp"'/pwned)'; t [ "$(ec)" = "15 3 30 3" ]; t [ ! -e "$tmp/pwned" ]; }
test_caps_dispatch_unchanged() { env_ EVAL_RUN_SENTINEL=5; t [ "$(FACTORY_ROOT="$tmp" DISPATCH_NOW="$NOW" bash "$cs" 2>/dev/null)" = "6 20 2 5 normal" ]; }

# --- budget.sh eval-* ---
comments() { jq -cn '[$ARGS.positional[] | {body: ., createdAt: "2026-12-08T16:00:00.000Z"}]' --args "$@"; }
at() { jq -cn --arg b "$1" --arg c "$2" '[{body: $b, createdAt: $c}]'; }
# Mirror: every eval-log run becomes a Linear comment like record.sh comment (OPS-111) writes.
rc_line() { printf '%s%s %s passed=%s/%s\n```json\n{}\n```' "$P" "$1" "$4" "$3" "$2"; } # suite cases passed runId
b() { local out rc; out="$(FACTORY_ROOT="$tmp" EVAL_LOG="$L" DISPATCH_LOG="$tmp/dispatch.log" DISPATCH_NOW="$NOW" bash "$bs" "$@" <<<"${C:-$(mirror)}")" && rc=0 || rc=$?
  if [ "${1:-}" = eval-log ] && [ "$rc" -eq 0 ]; then rc_line "$2" "$3" "$4" "$5" >> "$L.mirror"; printf '\n' >> "$L.mirror"; fi
  [ -z "$out" ] || printf '%s\n' "$out"; return "$rc"; }
code() { set +e; b "$@" >/dev/null 2>&1; c=$?; set -e; echo "$c"; }
fresh() { L="$tmp/$1.evals.log"; rm -f "$L" "$L.mirror"; rm -rf "$tmp/ops" "$tmp/.kill-switch" "$tmp/.stand-down"; }
# The mirror file holds whole bodies; rebuild comments from their first lines (the json block is not counted).
mirror() { local l=(); [ -f "$L.mirror" ] && while IFS= read -r x; do case "$x" in "$P"*) l+=("$x");; esac; done < "$L.mirror"; comments ${l[@]+"${l[@]}"}; }

test_check_fresh_day()   { fresh a; t [ "$(b eval-check)" = "cases_left=30 breacher_left=3 run_sentinel=15 run_breacher=3" ]; t [ "$(code eval-check)" -eq 0 ]; }
test_log_line_format()   { fresh b; out="$(b eval-log sentinel 13 11 r-20261208-1)"
  t [ "$(cat "$L")" = "$NOW	suite=sentinel	cases=13	passed=11	run=r-20261208-1" ]; t [ "$out" = "$(cat "$L")" ]; }
test_counts_today()      { fresh c; b eval-log sentinel 13 11 r1 >/dev/null; b eval-log breacher 2 1 r2 >/dev/null
  t [ "$(b eval-check)" = "cases_left=15 breacher_left=1 run_sentinel=15 run_breacher=1" ]; }
test_run_shrinks_to_left() { fresh d; b eval-log sentinel 13 13 r1 >/dev/null; b eval-log sentinel 13 13 r2 >/dev/null
  t [ "$(b eval-check)" = "cases_left=4 breacher_left=3 run_sentinel=4 run_breacher=3" ]; }
test_breacher_bounded_by_cases() { fresh d2; b eval-log sentinel 15 15 r1 >/dev/null; b eval-log sentinel 14 14 r2 >/dev/null
  t [ "$(b eval-check)" = "cases_left=1 breacher_left=1 run_sentinel=1 run_breacher=1" ]; }
test_yesterday_ignored() { fresh e; NOW=2026-12-07T22:00:00-0700 b eval-log sentinel 13 12 r0 >/dev/null
  local C; C="$(at "$(rc_line sentinel 13 12 r0)" 2026-12-08T05:00:00.000Z)" # 22:00 local yesterday
  t [ "$(C="$C" b eval-check)" = "cases_left=30 breacher_left=3 run_sentinel=15 run_breacher=3" ]; }
test_linear_today_by_local_date() { fresh e2; local C; C="$(at "$(rc_line sentinel 13 12 r0)" 2026-12-08T07:30:00Z)" # 00:30 local today
  t [ "$(C="$C" b eval-check)" = "cases_left=17 breacher_left=3 run_sentinel=15 run_breacher=3 drift=yes" ]; }
test_linear_higher_drift() { fresh f; b eval-log sentinel 5 5 r1 >/dev/null; local C
  C="$(comments "$(rc_line sentinel 5 5 r1)" "$(rc_line sentinel 13 13 r2)" "$(rc_line breacher 3 2 r3)")"
  t [ "$(C="$C" b eval-check)" = "cases_left=9 breacher_left=0 run_sentinel=9 run_breacher=0 drift=yes" ]; }
test_local_deleted_caps_hold() { fresh g; b eval-log sentinel 13 13 r1 >/dev/null; rm -f "$L"
  t [ "$(b eval-check)" = "cases_left=17 breacher_left=3 run_sentinel=15 run_breacher=3 drift=yes" ]; }
test_local_higher_wins() { fresh h; b eval-log sentinel 13 13 r1 >/dev/null; b eval-log breacher 3 3 r2 >/dev/null; local C
  C="$(comments "$(rc_line sentinel 13 13 r1)")"
  t [ "$(C="$C" b eval-check)" = "cases_left=14 breacher_left=0 run_sentinel=14 run_breacher=0 drift=yes" ]; }
test_in_sync_no_drift()  { fresh i; b eval-log breacher 1 1 r1 >/dev/null; t [ "$(b eval-check)" = "cases_left=29 breacher_left=2 run_sentinel=15 run_breacher=2" ]; }
test_spoofed_prefix_ignored() { fresh j; local C; C="$(comments "> $(rc_line sentinel 13 13 r1)" " $(rc_line sentinel 13 13 r2)" \
  "Note: $(rc_line sentinel 13 13 r3)" "[Sentinel] Eval run sentinel r4 passed=13/13" "[Overwatch] Dispatch run sentinel r5 passed=13/13" \
  "[overwatch] Eval run sentinel r6 passed=13/13")"
  t [ "$(C="$C" b eval-check)" = "cases_left=30 breacher_left=3 run_sentinel=15 run_breacher=3" ]; }
test_cap_reached_exit_4() { fresh k; local C; C="$(comments "$(rc_line sentinel 15 15 r1)" "$(rc_line sentinel 15 15 r2)")"
  set +e; out="$(C="$C" b eval-check 2>/dev/null)"; c=$?; set -e
  t [ "$c" -eq 4 ]; t [ "$out" = "cases_left=0 breacher_left=0 run_sentinel=0 run_breacher=0 drift=yes" ]; }
test_over_cap_floors_at_zero() { fresh k2; for i in 1 2 3; do b eval-log sentinel 15 15 "r$i" >/dev/null; done
  t [ "$(code eval-check)" -eq 4 ]; t [ "$(b eval-check 2>/dev/null)" = "cases_left=0 breacher_left=0 run_sentinel=0 run_breacher=0" ]; }
test_caps_from_config() { fresh k3; env_ SPRINT_UNTIL=2026-12-01 EVAL_DAILY_CASES=5 EVAL_RUN_SENTINEL=99; b eval-log sentinel 2 2 r1 >/dev/null
  t [ "$(b eval-check)" = "cases_left=3 breacher_left=3 run_sentinel=3 run_breacher=3" ]; rm -rf "$tmp/ops"; }
test_kill_switch_exit_3() { fresh l; touch "$tmp/.kill-switch"; t [ "$(code eval-check)" -eq 3 ]
  rm -f "$tmp/.kill-switch"; touch "$tmp/.stand-down"; t [ "$(code eval-check)" -eq 3 ]
  t [ "$(C='not json' code eval-check)" -eq 3 ]; rm -f "$tmp/.stand-down"; }
test_bad_json_exits_2()  { fresh m; t [ "$(C='not json' code eval-check)" -eq 2 ]; t [ "$(C='{"body":"x"}' code eval-check)" -eq 2 ]; t [ "$(C='[1]' code eval-check)" -eq 2 ]; }
test_missing_stdin_exits_2() { fresh n; set +e; FACTORY_ROOT="$tmp" EVAL_LOG="$L" DISPATCH_NOW="$NOW" bash "$bs" eval-check </dev/null >/dev/null 2>&1; c=$?; set -e; t [ "$c" -eq 2 ]; }
test_linear_malformed_run_fails_closed() { fresh o
  for body in "${P}garbage" "${P}sentinel r1 passed=14/13" "${P}planner r1 passed=1/1" "${P}sentinel r1;rm passed=1/1" "${P}sentinel r1 passed=x/1"; do
    t [ "$(C="$(comments "$body")" code eval-check)" -eq 2 ]; done
  t [ "$(C="$(at "$(rc_line sentinel 1 1 r1)" yesterday)" code eval-check)" -eq 2 ]
  t [ "$(C='[{"body":"[Overwatch] Eval run sentinel r1 passed=1/1"}]' code eval-check)" -eq 2 ]; }
test_corrupt_local_fails_closed() { fresh p
  for bad in garbage "$NOW	suite=planner	cases=1	passed=1	run=r1" "$NOW	suite=sentinel	cases=1	passed=2	run=r1" \
    "$NOW	suite=sentinel	cases=x	passed=1	run=r1" "$NOW	suite=sentinel	cases=1	passed=1" "$NOW	suite=sentinel	cases=1	passed=1	run=r1	x=1"; do
    printf '%s\n' "$bad" > "$L"; t [ "$(code eval-check)" -eq 2 ]; t [ "$(code eval-log sentinel 1 1 r9)" -eq 2 ]; done
  t [ "$(wc -l < "$L" | tr -d ' ')" -eq 1 ]; }
test_log_bad_args_exit_2() { fresh q
  for args in "planner 1 1 r1" "sentinel x 1 r1" "sentinel 1 2 r1" "sentinel 1 1" "sentinel 1 1 r;1" "sentinel 1 1 -r" "sentinel -1 0 r1" "sentinel 1 1 r1 extra"; do
    # shellcheck disable=SC2086
    t [ "$(code eval-log $args)" -eq 2 ]; done
  t [ "$(code eval-log sentinel 1 1 '')" -eq 2 ]; t [ "$(code eval-log sentinel 1 1 "$(printf 'r1\tx')")" -eq 2 ]; t [ ! -e "$L" ]; }
test_log_default_path() { fresh r; set +e; FACTORY_ROOT="$tmp" DISPATCH_NOW="$NOW" bash "$bs" eval-log breacher 3 2 r1 >/dev/null 2>&1; c=$?; set -e
  t [ "$c" -eq 0 ]; t [ "$(cat "$tmp/logs/evals.log")" = "$NOW	suite=breacher	cases=3	passed=2	run=r1" ]; rm -rf "$tmp/logs"; }
test_eval_issue_from_config() { fresh s; mkdir -p "$tmp/ops"; printf '# c\nDISPATCH_LOG_ISSUE=OPS-93\nEVAL_LOG_ISSUE=OPS-124\n' > "$tmp/ops/dispatch.env"
  t [ "$(b eval-issue)" = "OPS-124" ]; t [ "$(b issue)" = "OPS-93" ]
  printf 'EVAL_LOG_ISSUE=$(touch %s/pwned)\n' "$tmp" > "$tmp/ops/dispatch.env"; t [ "$(code eval-issue)" -eq 2 ]; t [ ! -e "$tmp/pwned" ]
  printf 'DISPATCH_LOG_ISSUE=OPS-93\n' > "$tmp/ops/dispatch.env"; t [ "$(code eval-issue)" -eq 2 ]
  rm -f "$tmp/ops/dispatch.env"; t [ "$(code eval-issue)" -eq 2 ]; rm -rf "$tmp/ops"; }
test_eval_does_not_touch_dispatch_log() { fresh u; b eval-log sentinel 1 1 r1 >/dev/null; t [ ! -e "$tmp/dispatch.log" ]; }

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "eval-budget: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
