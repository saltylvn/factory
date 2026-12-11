#!/usr/bin/env bash
# Tests for skills/recon/scripts/credits.sh (Firecrawl credit guard). Usage: bash tests/recon-credits.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
cs="$here/skills/recon/scripts/credits.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
run() { RECON_LEDGER="$L" RECON_NOW="${M:-2026-12}-07T04:00:00Z" RECON_CREDIT_CAP="${CAP:-100}" RECON_CREDIT_STOP_PCT="${PCT:-80}" bash "$cs" "$@"; }
code() { set +e; run "$@" >/dev/null 2>&1; c=$?; set -e; echo "$c"; }
rec() { run "$@" >/dev/null 2>&1 || true; }  # record spend; exit code checked separately
fresh() { L="$tmp/$1.tsv"; rm -f "$L"; }

test_empty_ledger_ok()   { fresh a; t [ "$(run check)" = "used=0 cap=100 stop_at=80 left=80" ]; t [ "$(code check)" -eq 0 ]; }
test_spend_adds()        { fresh b; rec spend 30 GH-14; rec spend 5 GH-14; t [ "$(run check)" = "used=35 cap=100 stop_at=80 left=45" ]; }
test_stop_at_threshold() { fresh c; rec spend 80 GH-1; t [ "$(code check)" -eq 3 ]; }
test_below_threshold()   { fresh d; rec spend 79 GH-1; t [ "$(code check)" -eq 0 ]; }
test_other_month_ignored() { fresh e; M=2026-11 rec spend 90 GH-1; t [ "$(code check)" -eq 0 ]; t [ "$(run check)" = "used=0 cap=100 stop_at=80 left=80" ]; }
test_ledger_format()     { fresh f; rec spend 2 GH-9; t grep -qE '^2026-12-[0-9]{2}T[0-9:]+Z	2	GH-9$' "$L"; }
# Spent credits are always recorded (the ledger must never undercount); crossing the line signals stop.
test_spend_records_and_signals_stop() { fresh g; t [ "$(code spend 79 GH-1)" -eq 0 ]; t [ "$(code spend 1 GH-1)" -eq 3 ]; t [ "$(wc -l < "$L" | tr -d ' ')" -eq 2 ]; }
test_bad_amount()        { fresh h; t [ "$(code spend 0 GH-1)" -eq 2 ]; t [ "$(code spend -3 GH-1)" -eq 2 ]; t [ "$(code spend abc GH-1)" -eq 2 ]; }
test_bad_mission()       { fresh i; t [ "$(code spend 1 'x;rm -rf /')" -eq 2 ]; t [ ! -e "$L" ]; }
# The queue's ids are GH-<n>: the old team ids are refused, and the message says what is expected.
test_mission_must_be_a_queue_id() {
  fresh m; t [ "$(code spend 1 SLTY-1)" -eq 2 ]; t [ "$(code spend 1 OPS-9)" -eq 2 ]; t [ "$(code spend 1 GH-0)" -eq 2 ]; t [ ! -e "$L" ]
  t [ "$(run spend 1 SLTY-1 2>&1 || true)" = "credits.sh: mission must look like GH-14" ]
}
test_bad_command()       { fresh j; t [ "$(code nope)" -eq 2 ]; }
test_bad_cap()           { fresh k; CAP=zero; t [ "$(code check)" -eq 2 ]; CAP=100; }
test_corrupt_line_fails_closed() { fresh l; printf 'garbage line\n' > "$L"; t [ "$(code check)" -eq 2 ]; }

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "recon-credits: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
