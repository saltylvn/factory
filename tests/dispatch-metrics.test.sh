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

test_window_in_days() { fresh g; line 2026-12-01T10:00:00-0800 1 'OPS-1:recon:intel:ok:dur=999:tok=-:fix=-:round=-'
  line 2026-12-07T10:00:00-0800 1 'OPS-2:recon:intel:ok:dur=10:tok=-:fix=-:round=-'
  t [ "$(m summary 2 | sed -n 2p)" = "$(printf 'recon\tintel\t1\t1\t0\t10\t10\t-\t-\t-')" ]
  t [ "$(m summary 1)" = "metrics: no actions in the last 1 days" ]
  t [ "$(m summary 30 | sed -n 2p)" = "$(printf 'recon\tintel\t2\t2\t0\t504.5\t999\t-\t-\t-')" ]; }

test_no_ticket_ids_in_output() { fresh h; line "$D" 1 'OPS-77:breacher:fix:ok:dur=5:tok=1:fix=1:round=-'; t [ "$(m summary | grep -c 'OPS-')" -eq 0 ]; }

test_bad_input_exit_2() { fresh i; line "$D" 1 'OPS-1:breacher:build:ok:dur=x:tok=-:fix=-:round=-'; t [ "$(code summary)" -eq 2 ]
  fresh j; printf 'garbage\n' > "$L"; t [ "$(code summary)" -eq 2 ]
  fresh k; t [ "$(code summary 0)" -eq 2 ]; t [ "$(code summary x)" -eq 2 ]; t [ "$(code nope)" -eq 2 ]; t [ "$(code)" -eq 2 ]; }

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "dispatch-metrics: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
