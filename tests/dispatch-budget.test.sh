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
# check reads the log issue's comments on stdin: C when set, else the mirror. Like /dispatch
# Step 5, every line `log` prints is mirrored as a "[Overwatch] Dispatch run <line>" comment.
P='[Overwatch] Dispatch run '
comments() { jq -cn '[$ARGS.positional[] | {body: ., createdAt: "2026-12-06T17:00:00.000Z"}]' --args "$@"; }
mirror() { local l=(); [ -f "$L.mirror" ] && while IFS= read -r x; do l+=("$P$x"); done < "$L.mirror"; comments ${l[@]+"${l[@]}"}; }
b() { local out rc; out="$(FACTORY_ROOT="$tmp" DISPATCH_LOG="$L" DISPATCH_NOW="$NOW" bash "$bs" "$@" <<<"${C:-$(mirror)}")" && rc=0 || rc=$?
  if [ "${1:-}" = log ] && [ "$rc" -eq 0 ]; then printf '%s\n' "$out" >> "$L.mirror"; fi
  [ -z "$out" ] || printf '%s\n' "$out"; return "$rc"; }
code() { set +e; b "$@" >/dev/null 2>&1; c=$?; set -e; echo "$c"; }
fresh() { L="$tmp/$1.log"; rm -f "$L" "$L.mirror"; }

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
test_gh_ids_logged_and_mirrored() { fresh j0; b log 1 GH-1:breacher:build:ok:dur=4:tok=-:fix=0:round=-:ord=p-.d-.t- GH-2:team-alpha:check:ok >/dev/null
  t [ "$(cat "$L")" = "$NOW	actions=2	deferred=1	GH-1:breacher:build:ok:dur=4:tok=-:fix=0:round=-:ord=p-.d-.t-,GH-2:team-alpha:check:ok" ]
  rm -f "$L"; t [ "$(b check | cut -d' ' -f1-2)" = "breacher_left=5 actions_left=18" ]; }   # the mirror alone (a lost local log) still counts
test_bad_item()        { fresh j; t [ "$(code log 0 'SLTY-1:breacher:build:ok;rm')" -eq 2 ]; t [ "$(code log 0 SLTY-1:wizard:build:ok)" -eq 2 ]; t [ ! -e "$L" ]; }
test_bad_deferred()    { fresh k; t [ "$(code log x)" -eq 2 ]; }
# Per-run metrics (OPS-58): optional :dur=<s>:tok=<n|->:fix=<n|->:round=<n|-> suffix.
M1='OPS-1:breacher:build:ok:dur=420:tok=81234:fix=1:round=-'
M2='OPS-2:sentinel:review:failed:dur=95:tok=-:fix=-:round=2'
test_metrics_items_logged() { fresh m1; b log 0 "$M1" "$M2" >/dev/null
  t [ "$(cat "$L")" = "$NOW	actions=2	deferred=0	$M1,$M2" ]
  t [ "$(b check)" = "breacher_left=5 actions_left=18 run_breacher=2 run_actions=5 escalated=no mode=normal" ]; }
test_old_and_new_items_mix() { fresh m2; b log 0 SLTY-1:recon:intel:ok "$M1" >/dev/null; b log 0 SLTY-3:breacher:fix:ok >/dev/null
  t [ "$(b check)" = "breacher_left=4 actions_left=17 run_breacher=2 run_actions=5 escalated=no mode=normal" ]; }
test_metrics_in_linear_mirror() { fresh m3; local C; C="$(comments "$(run 2 "$M1,$M2")")"
  t [ "$(C="$C" b check)" = "breacher_left=5 actions_left=18 run_breacher=2 run_actions=5 escalated=no mode=normal drift=yes" ]; }
test_malformed_metrics_exit_2() { fresh m4
  for bad in 'OPS-1:breacher:build:ok:dur=abc:tok=-:fix=-:round=-' 'OPS-1:breacher:build:ok:dur=5' \
    'OPS-1:breacher:build:ok:dur=5:tok=1:fix=0' 'OPS-1:breacher:build:ok:tok=1:dur=5:fix=0:round=-' \
    'OPS-1:breacher:build:ok:dur=-:tok=-:fix=-:round=-' 'OPS-1:breacher:build:ok:dur=5:tok=1:fix=0:round=1:x=1' \
    'OPS-1:breacher:build:ok:dur=5:tok=~1:fix=0:round=-' 'OPS-1:breacher:build:ok:'; do
    t [ "$(code log 0 "$bad")" -eq 2 ]; done; t [ ! -e "$L" ]
  printf '%s\tactions=1\tdeferred=0\tOPS-1:breacher:build:ok:dur=x:tok=-:fix=-:round=-\n' "$NOW" > "$L"; t [ "$(code check)" -eq 2 ]; }
test_corrupt_fails_closed() { fresh l; printf 'garbage\n' > "$L"; t [ "$(code check)" -eq 2 ]; }
test_count_mismatch_fails_closed() { fresh n; printf '%s\tactions=3\tdeferred=0\tSLTY-1:recon:intel:ok\n' "$NOW" > "$L"; t [ "$(code check)" -eq 2 ]; }
test_bad_command()     { fresh m; t [ "$(code nope)" -eq 2 ]; }
# merge-gate.sh (OPS-88) appends "[Overwatch] Auto-merged <owner/repo>#<n>": not an action, never counted.
test_auto_merged_line_skipped() { fresh am; b log 0 SLTY-1:breacher:build:ok >/dev/null
  printf '%s\t[Overwatch] Auto-merged saltylvn/the-factory#51\n' "$NOW" >> "$L"
  t [ "$(code check)" -eq 0 ]
  t [ "$(b check)" = "breacher_left=5 actions_left=19 run_breacher=2 run_actions=5 escalated=no mode=normal" ]; }
test_auto_merged_malformed_fails_closed() { local bad
  for bad in '[Overwatch] Auto-merged factory#51' '[Overwatch] Auto-merged saltylvn/the-factory#' '[Overwatch] Auto-merged saltylvn/the-factory#51 extra' \
             '[Overwatch] Auto-merged saltylvn/the-factory#5x' '[Sentinel] Auto-merged saltylvn/the-factory#51'; do
    fresh an; printf '%s\t%s\n' "$NOW" "$bad" > "$L"; t [ "$(code check)" -eq 2 ]; done
  fresh ao; printf '%s\t[Overwatch] Auto-merged o/r#1\textra\n' "$NOW" > "$L"; t [ "$(code check)" -eq 2 ]; }
# Sentinel Teams: each Team run is one action against the daily budget, never a Breacher action.
test_team_checks_count_as_actions() { fresh tm; b log 0 OPS-1:team-alpha:check:ok OPS-1:team-bravo:check:failed OPS-1:sentinel:review:ok >/dev/null
  t [ "$(b check)" = "breacher_left=6 actions_left=17 run_breacher=2 run_actions=5 escalated=no mode=normal" ]; }
test_team_bad_action_rejected() { fresh tn; t [ "$(code log 0 OPS-1:team-alpha:review:ok)" -eq 2 ]; t [ "$(code log 0 OPS-1:team-charlie:check:ok)" -eq 2 ]; t [ ! -e "$L" ]; }
test_team_checks_count_from_linear() { fresh to; local C; C="$(comments "$(run 3 OPS-1:team-alpha:check:ok,OPS-1:team-bravo:check:ok,OPS-1:sentinel:review:ok)")"
  t [ "$(C="$C" b check)" = "breacher_left=6 actions_left=17 run_breacher=2 run_actions=5 escalated=no mode=normal drift=yes" ]; }

# Linear mirror: comments on the dispatch log issue, max(local, Linear) per counter.
run() { printf '%s%s\tactions=%s\tdeferred=0\t%s' "$P" "$NOW" "$1" "$2"; }
three='SLTY-1:breacher:build:ok,SLTY-2:breacher:fix:ok,SLTY-3:recon:intel:ok'
test_log_prints_line()  { fresh o; out="$(b log 1 SLTY-1:breacher:build:ok)"; t [ "$out" = "$(cat "$L")" ]; t [ "$out" = "$NOW	actions=1	deferred=1	SLTY-1:breacher:build:ok" ]; }
test_linear_wins_when_local_truncated() { fresh p; local C; b log 0 SLTY-1:recon:intel:ok >/dev/null
  C="$(comments "$(run 1 SLTY-1:recon:intel:ok)" "$(run 3 "$three")")"
  t [ "$(C="$C" b check)" = "breacher_left=4 actions_left=16 run_breacher=2 run_actions=5 escalated=no mode=normal drift=yes" ]; }
test_local_deleted_after_runs() { fresh q2; b log 0 SLTY-1:breacher:build:ok SLTY-2:breacher:build:ok >/dev/null; rm -f "$L"
  t [ "$(b check)" = "breacher_left=4 actions_left=18 run_breacher=2 run_actions=5 escalated=no mode=normal drift=yes" ]; }
test_local_deleted_caps_hold() { fresh q; local C; items=""; for i in 1 2 3 4; do items="$items,SLTY-1$i:recon:intel:ok,SLTY-2$i:sentinel:review:ok,SLTY-3$i:recon:intel:ok,SLTY-4$i:sentinel:review:ok,SLTY-5$i:recon:intel:ok"; done
  C="$(comments "$(run 20 "${items#,}")")"
  set +e; out="$(C="$C" b check 2>/dev/null)"; c=$?; set -e
  t [ "$c" -eq 4 ]; t [ "$out" = "breacher_left=6 actions_left=0 run_breacher=0 run_actions=0 escalated=no mode=normal drift=yes" ]; t [ ! -e "$L" ]; }
test_local_higher_wins() { fresh r; local C; b log 0 SLTY-1:breacher:build:ok SLTY-2:breacher:build:ok >/dev/null
  C="$(comments "$(run 1 SLTY-3:recon:intel:ok)")"
  t [ "$(C="$C" b check)" = "breacher_left=4 actions_left=18 run_breacher=2 run_actions=5 escalated=no mode=normal drift=yes" ]; }
test_in_sync_no_drift() { fresh s2; local C; b log 0 SLTY-1:breacher:build:ok >/dev/null
  t [ "$(b check)" = "breacher_left=5 actions_left=19 run_breacher=2 run_actions=5 escalated=no mode=normal" ]; }
test_linear_spaces_for_tabs() { fresh u; local C; C="$(comments "${P}${NOW} actions=1 deferred=0 SLTY-1:breacher:build:ok")"
  t [ "$(C="$C" b check)" = "breacher_left=5 actions_left=19 run_breacher=2 run_actions=5 escalated=no mode=normal drift=yes" ]; }
test_linear_yesterday_ignored() { fresh v; local C; C="$(comments "${P}2026-12-05T19:00:00-0800	actions=1	deferred=0	SLTY-1:breacher:build:ok")"
  t [ "$(C="$C" b check)" = "breacher_left=6 actions_left=20 run_breacher=2 run_actions=5 escalated=no mode=normal" ]; }
test_linear_without_prefix_ignored() { fresh w; local C; C="$(comments "$(run 3 "$three" | sed 's/^\[Overwatch\] //')" "[Sentinel] Dispatch run $NOW	actions=1	deferred=0	SLTY-1:breacher:build:ok")"
  t [ "$(C="$C" b check)" = "breacher_left=6 actions_left=20 run_breacher=2 run_actions=5 escalated=no mode=normal" ]; }
test_linear_quoted_prefix_ignored() { fresh x; local C; C="$(comments "> $(run 3 "$three")" "Note: $(run 3 "$three")" " $(run 3 "$three")")"
  t [ "$(C="$C" b check)" = "breacher_left=6 actions_left=20 run_breacher=2 run_actions=5 escalated=no mode=normal" ]; }
test_linear_bad_json_exits_2() { fresh y; t [ "$(C='not json' code check)" -eq 2 ]; t [ "$(C='{"body":"x"}' code check)" -eq 2 ]; t [ "$(C='[1]' code check)" -eq 2 ]; }
test_linear_missing_stdin_exits_2() { fresh z; set +e; FACTORY_ROOT="$tmp" DISPATCH_LOG="$L" DISPATCH_NOW="$NOW" bash "$bs" check </dev/null >/dev/null 2>&1; c=$?; set -e; t [ "$c" -eq 2 ]; }
test_linear_corrupt_run_fails_closed() { fresh z2; t [ "$(C="$(comments "${P}garbage")" code check)" -eq 2 ]
  t [ "$(C="$(comments "$(run 3 SLTY-1:recon:intel:ok)")" code check)" -eq 2 ]; }
test_log_issue_from_config() { mkdir -p "$tmp/ops"; printf '# c\nDISPATCH_LOG_ISSUE=GH-93\n' > "$tmp/ops/dispatch.env"; fresh i2
  t [ "$(b issue)" = "GH-93" ]; printf 'DISPATCH_LOG_ISSUE=$(touch %s/pwned)\n' "$tmp" > "$tmp/ops/dispatch.env"
  t [ "$(code issue)" -eq 2 ]; t [ ! -e "$tmp/pwned" ]; rm -f "$tmp/ops/dispatch.env"; t [ "$(code issue)" -eq 2 ]; rm -rf "$tmp/ops"; }
test_log_issue_must_be_one_id() { mkdir -p "$tmp/ops"; fresh i3; local v
  for v in 'GH-1 GH-2' 'GH-' 'GH-x' 'gh-93' '93' 'GH-93;ls' '-93'; do printf 'DISPATCH_LOG_ISSUE=%s\n' "$v" > "$tmp/ops/dispatch.env"; t [ "$(code issue)" -eq 2 ]; done; rm -rf "$tmp/ops"; }
# The repo's own config names the log issue (an OPS id until the migration PR sets the GH-<n> of the new one).
test_repo_config_has_log_issue() { t grep -qE '^[A-Z]+-[0-9]+$' <<<"$(FACTORY_ROOT="$here" bash "$bs" issue)"; }

# route.sh honours the per-run caps the budget hands it
board() { jq -cn '{missions: [range(1;5) | {id: "SLTY-\(.)", state: "Todo", labels: ["agent-ok"], comments: [], blockedBy: [], pr: null, project: "Factory"}]}'; }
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
