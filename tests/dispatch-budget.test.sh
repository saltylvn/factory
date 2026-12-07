#!/usr/bin/env bash
# Tests for skills/dispatch/scripts/budget.sh (daily caps + run log) and route.sh cap overrides.
# Usage: bash tests/dispatch-budget.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
bs="$here/skills/dispatch/scripts/budget.sh"; rt="$here/skills/dispatch/scripts/route.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
NOW=2026-12-06T09:00:00-0800
b() { FACTORY_ROOT="$tmp" DISPATCH_LOG="$L" DISPATCH_NOW="$NOW" bash "$bs" "$@"; }
code() { set +e; b "$@" >/dev/null 2>&1; c=$?; set -e; echo "$c"; }
fresh() { L="$tmp/$1.log"; rm -f "$L"; }

test_fresh_day()        { fresh a; t [ "$(b check)" = "breacher_left=6 actions_left=20 run_breacher=2 run_actions=5 escalated=no mode=normal" ]; t [ "$(code check)" -eq 0 ]; }
test_log_line_format()  { fresh b; b log 1 SLTY-1:breacher:build:ok SLTY-2:sentinel:review:failed >/dev/null
  t [ "$(cat "$L")" = "$NOW	actions=2	deferred=1	SLTY-1:breacher:build:ok,SLTY-2:sentinel:review:failed" ]; }
test_empty_run_logged() { fresh c; b log 0 >/dev/null; t [ "$(cat "$L")" = "$NOW	actions=0	deferred=0	-" ]; }
test_counts_today()     { fresh d; b log 0 SLTY-1:breacher:build:ok SLTY-2:breacher:fix:ok SLTY-3:recon:intel:ok >/dev/null
  t [ "$(b check)" = "breacher_left=4 actions_left=17 run_breacher=2 run_actions=5 escalated=no mode=normal" ]; }
test_yesterday_ignored() { fresh e; NOW=2026-12-05T19:00:00-0800 b log 0 SLTY-1:breacher:build:ok SLTY-2:breacher:build:ok >/dev/null
  t [ "$(b check)" = "breacher_left=6 actions_left=20 run_breacher=2 run_actions=5 escalated=no mode=normal" ]; }
test_breacher_cap_shrinks_run() { fresh f; for i in 1 2 3 4 5; do b log 0 SLTY-$i:breacher:build:ok >/dev/null; done
  t [ "$(b check)" = "breacher_left=1 actions_left=15 run_breacher=1 run_actions=5 escalated=no mode=normal" ]; }
test_breacher_cap_reached_others_continue() { fresh g; for i in 1 2 3 4 5 6; do b log 0 SLTY-$i:breacher:build:ok >/dev/null; done
  t [ "$(b check)" = "breacher_left=0 actions_left=14 run_breacher=0 run_actions=5 escalated=no mode=normal" ]; t [ "$(code check)" -eq 0 ]; }
test_action_cap_reached() { fresh h; for i in 1 2 3 4; do b log 0 SLTY-1$i:recon:intel:ok SLTY-2$i:sentinel:review:ok SLTY-3$i:recon:intel:ok SLTY-4$i:sentinel:review:ok SLTY-5$i:recon:intel:ok >/dev/null; done
  t [ "$(code check)" -eq 4 ]; t [ "$(b check 2>/dev/null)" = "breacher_left=6 actions_left=0 run_breacher=0 run_actions=0 escalated=no mode=normal" ]; }
test_escalated_once_per_day() { fresh i; b escalated >/dev/null; t [ "$(b check | grep -o 'escalated=[a-z]*')" = "escalated=yes" ]
  NOW=2026-12-07T09:00:00-0800; t [ "$(b check | grep -o 'escalated=[a-z]*')" = "escalated=no" ]; NOW=2026-12-06T09:00:00-0800; }
test_bad_item()        { fresh j; t [ "$(code log 0 'SLTY-1:breacher:build:ok;rm')" -eq 2 ]; t [ "$(code log 0 SLTY-1:wizard:build:ok)" -eq 2 ]; t [ ! -e "$L" ]; }
test_bad_deferred()    { fresh k; t [ "$(code log x)" -eq 2 ]; }
test_corrupt_fails_closed() { fresh l; printf 'garbage\n' > "$L"; t [ "$(code check)" -eq 2 ]; }
test_count_mismatch_fails_closed() { fresh n; printf '%s\tactions=3\tdeferred=0\tSLTY-1:recon:intel:ok\n' "$NOW" > "$L"; t [ "$(code check)" -eq 2 ]; }
test_bad_command()     { fresh m; t [ "$(code nope)" -eq 2 ]; }

# route.sh honours the per-run caps the budget hands it
board() { jq -cn '{missions: [range(1;5) | {id: "SLTY-\(.)", state: "Todo", labels: ["agent-ok"], comments: [], blockedBy: [], pr: null}]}'; }
rcount() { FACTORY_ROOT="$tmp" ROUTE_MAX_BREACHER="$1" ROUTE_MAX_ACTIONS="$2" bash "$rt" <<<"$(board)" | jq '.actions | length'; }
test_route_respects_budget() { t [ "$(rcount 1 5)" -eq 1 ]; t [ "$(rcount 0 5)" -eq 0 ]; t [ "$(rcount 2 1)" -eq 1 ]; }
test_route_defaults_unchanged() { t [ "$(FACTORY_ROOT="$tmp" bash "$rt" <<<"$(board)" | jq '.actions | length')" -eq 2 ]; }
test_route_rejects_bad_cap() { set +e; FACTORY_ROOT="$tmp" ROUTE_MAX_ACTIONS=lots bash "$rt" <<<"$(board)" >/dev/null 2>&1; c=$?; set -e; t [ "$c" -eq 2 ]; }
test_route_cannot_raise_caps() { t [ "$(rcount 9 9)" -eq 2 ]; }
# Sprint: an active ops/sprint.env raises the ceiling, still bounded.
test_sprint_raises_run_and_daily_caps() { mkdir -p "$tmp/ops"; printf 'SPRINT_UNTIL=2099-01-01\nDAILY_BREACHER=20\nDAILY_ACTIONS=60\nRUN_BREACHER=4\nRUN_ACTIONS=8\n' > "$tmp/ops/sprint.env"; fresh s
  t [ "$(b check)" = "breacher_left=20 actions_left=60 run_breacher=4 run_actions=8 escalated=no mode=sprint" ]
  t [ "$(rcount 9 9)" -eq 4 ]; rm -rf "$tmp/ops"; }

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "dispatch-budget: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
