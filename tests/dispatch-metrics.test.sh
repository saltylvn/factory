#!/usr/bin/env bash
# Tests for skills/dispatch/scripts/metrics.sh (per-run metrics summary from the dispatch log).
# Usage: bash tests/dispatch-metrics.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
ms="$here/skills/dispatch/scripts/metrics.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
NOW=2026-12-08T09:00:00-0800
m() { DISPATCH_LOG="$L" DISPATCH_NOW="$NOW" bash "$ms" "$@"; }
code() { set +e; m "$@" >/dev/null 2>&1; c=$?; set -e; echo "$c"; }
fresh() { L="$tmp/$1.log"; rm -f "$L"; }
line() { printf '%s\tactions=%s\tdeferred=0\t%s\n' "$1" "$2" "$3" >> "$L"; }
D=2026-12-08T08:00:00-0800

test_empty_log() { fresh a; : > "$L"; t [ "$(m summary)" = "metrics: no actions in the last 7 days" ]; t [ "$(code summary)" -eq 0 ]; }
test_missing_log() { fresh b; t [ "$(m summary 3)" = "metrics: no actions in the last 3 days" ]; }
test_empty_runs_only() { fresh c; line "$D" 0 -; printf '%s\tevent=cap-reached\n' "$D" >> "$L"; t [ "$(m summary)" = "metrics: no actions in the last 7 days" ]; }

# merge-gate.sh (OPS-88) appends "[Overwatch] Auto-merged <owner/repo>#<n>": skipped, never an action.
test_auto_merged_line_skipped() { fresh am; line "$D" 1 'OPS-1:breacher:build:ok'; printf '%s\t[Overwatch] Auto-merged saltylvn/the-factory#51\n' "$D" >> "$L"
  t [ "$(code summary)" -eq 0 ]
  t [ "$(m summary | sed -n 2p)" = "$(printf 'breacher\tbuild\t1\t1\t0\t-\t-\t-\t-\t-')" ]; }
test_auto_merged_malformed_fails_closed() { local bad
  for bad in '[Overwatch] Auto-merged factory#51' '[Overwatch] Auto-merged saltylvn/the-factory#51 extra' '[Overwatch] Auto-merged saltylvn/the-factory#x'; do
    fresh an; printf '%s\t%s\n' "$D" "$bad" > "$L"; t [ "$(code summary)" -eq 2 ]; done; }

test_old_lines_counted_without_metrics() { fresh d; line "$D" 2 'OPS-1:breacher:build:ok,OPS-2:breacher:build:failed'
  t [ "$(m summary)" = "$(printf 'agent\taction\tcount\tok\tfailed\tdur_median\tdur_max\ttok_total\tfix_mean\tround_mean\nbreacher\tbuild\t2\t1\t1\t-\t-\t-\t-\t-')" ]; }

test_old_and_new_lines() { fresh e
  line "$D" 1 'OPS-1:breacher:build:ok'
  line "$D" 3 'OPS-2:breacher:build:ok:dur=300:tok=1000:fix=0:round=-,OPS-3:breacher:build:ok:dur=100:tok=-:fix=2:round=-,OPS-4:sentinel:review:ok:dur=60:tok=500:fix=-:round=1'
  line "$D" 2 'OPS-5:breacher:build:failed:dur=200:tok=3000:fix=3:round=-,OPS-4:sentinel:review:ok:dur=90:tok=700:fix=-:round=2'
  out="$(m summary)"
  t [ "$(sed -n 2p <<<"$out")" = "$(printf 'breacher\tbuild\t4\t3\t1\t200\t300\t4000\t1.7\t-')" ]
  t [ "$(sed -n 3p <<<"$out")" = "$(printf 'sentinel\treview\t2\t2\t0\t75\t90\t1200\t-\t1.5')" ]
  t [ "$(wc -l <<<"$out" | tr -d ' ')" -eq 3 ]; }

test_missing_tokens_never_estimated() { fresh f; line "$D" 2 'OPS-1:recon:intel:ok:dur=40:tok=-:fix=-:round=-,OPS-2:recon:intel:ok:dur=20:tok=-:fix=-:round=-'
  t [ "$(m summary | sed -n 2p)" = "$(printf 'recon\tintel\t2\t2\t0\t30\t40\t-\t-\t-')" ]; }

# OPS-72: research is the new action name; old intel lines stay valid and are summarised under their own name.
test_research_items_valid() { fresh r; line "$D" 2 'OPS-1:recon:research:ok:dur=40:tok=-:fix=-:round=-:ord=p2.d-.t-,OPS-2:recon:intel:ok'
  out="$(m summary)"; t [ "$(code summary)" -eq 0 ]
  t [ "$(sed -n 3p <<<"$out")" = "$(printf 'recon\tresearch\t1\t1\t0\t40\t40\t-\t-\t-')" ]; }

test_window_in_days() { fresh g; line 2026-12-01T10:00:00-0800 1 'OPS-1:recon:intel:ok:dur=999:tok=-:fix=-:round=-'
  line 2026-12-07T10:00:00-0800 1 'OPS-2:recon:intel:ok:dur=10:tok=-:fix=-:round=-'
  t [ "$(m summary 2 | sed -n 2p)" = "$(printf 'recon\tintel\t1\t1\t0\t10\t10\t-\t-\t-')" ]
  t [ "$(m summary 1)" = "metrics: no actions in the last 1 days" ]
  t [ "$(m summary 30 | sed -n 2p)" = "$(printf 'recon\tintel\t2\t2\t0\t504.5\t999\t-\t-\t-')" ]; }

test_no_ticket_ids_in_output() { fresh h; line "$D" 1 'OPS-77:breacher:fix:ok:dur=5:tok=1:fix=1:round=-'; t [ "$(m summary | grep -c 'OPS-')" -eq 0 ]; }

test_bad_input_exit_2() { fresh i; line "$D" 1 'OPS-1:breacher:build:ok:dur=x:tok=-:fix=-:round=-'; t [ "$(code summary)" -eq 2 ]
  fresh j; printf 'garbage\n' > "$L"; t [ "$(code summary)" -eq 2 ]
  fresh k; t [ "$(code summary 0)" -eq 2 ]; t [ "$(code summary x)" -eq 2 ]; t [ "$(code nope)" -eq 2 ]; t [ "$(code)" -eq 2 ]; }

test_team_items_old_and_new_formats() { fresh tm
  line "$D" 3 'OPS-1:team-alpha:check:ok,OPS-1:team-bravo:check:failed,OPS-1:sentinel:review:ok'
  line "$D" 3 'OPS-2:team-alpha:check:ok:dur=40:tok=900:fix=-:round=-,OPS-2:team-bravo:check:ok:dur=50:tok=-:fix=-:round=-,OPS-2:sentinel:review:ok:dur=60:tok=-:fix=-:round=1'
  out="$(m summary)"; t [ "$(code summary)" -eq 0 ]
  t [ "$(sed -n 3p <<<"$out")" = "$(printf 'team-alpha\tcheck\t2\t2\t0\t40\t40\t900\t-\t-')" ]
  t [ "$(sed -n 4p <<<"$out")" = "$(printf 'team-bravo\tcheck\t2\t1\t1\t50\t50\t-\t-\t-')" ]
  t [ "$(wc -l <<<"$out" | tr -d ' ')" -eq 4 ]; }

test_bad_team_items_exit_2() { fresh tn; line "$D" 1 'OPS-1:team-charlie:check:ok'; t [ "$(code summary)" -eq 2 ]
  fresh to; line "$D" 1 'OPS-1:team-alpha:review:ok:dur=1:tok=-:fix=-:round=-'; t [ "$(code summary)" -eq 2 ]; }

# One item rule: metrics.sh and budget.sh must accept exactly the same items.
test_item_rule_shared_with_budget() { local b="$here/skills/dispatch/scripts/budget.sh" i bc mc
  for i in OPS-1:team-alpha:check:ok OPS-1:team-bravo:check:failed:dur=3:tok=-:fix=-:round=- OPS-1:breacher:build:ok \
           OPS-1:recon:intel:ok:dur=1:tok=2:fix=-:round=- OPS-1:team-charlie:check:ok OPS-1:team-alpha:build:ok OPS-1:breacher:check:ok \
           OPS-1:sentinel:review:ok:dur=1 OPS-1:sentinel:review:ok:dur=1:tok=x:fix=-:round=-; do
    fresh ir; set +e; DISPATCH_LOG="$L" DISPATCH_NOW="$NOW" DISPATCH_DAILY_BREACHER=6 DISPATCH_DAILY_ACTIONS=20 bash "$b" log 0 "$i" >/dev/null 2>&1; bc=$?; set -e
    fresh ir; line "$D" 1 "$i"; mc="$(code summary)"
    t [ "$i:$bc" = "$i:$mc" ]
  done
  t grep -q 'item-rule.sh' "$here/skills/dispatch/scripts/budget.sh"; t grep -q 'item-rule.sh' "$ms"
  t [ "$(grep -c "^ITEM=" "$ms" "$b" | awk -F: '{s += $2} END {print s}')" -eq 0 ]; }

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "dispatch-metrics: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
