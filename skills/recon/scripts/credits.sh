#!/usr/bin/env bash
# Recon's Firecrawl credit guard: a local, append-only ledger of credits spent this
# month. Conservative by design: the Firecrawl dashboard is the source of truth.
#   credits.sh check                 -> used=<n> cap=<n> stop_at=<n> left=<n>; exit 3 at/over stop_at
#   credits.sh spend <n> <MISSION>   -> always records n credits; exit 3 if that reaches stop_at
# Env: RECON_LEDGER (default ~/Builder/logs/recon-credits.tsv), RECON_CREDIT_CAP (default 500),
#      RECON_CREDIT_STOP_PCT (default 80), RECON_NOW (ISO time, tests only). Exit 2 = bad usage/input.
set -euo pipefail
die() { echo "credits.sh: $*" >&2; exit 2; }
ledger="${RECON_LEDGER:-$HOME/Builder/logs/recon-credits.tsv}"
cap="${RECON_CREDIT_CAP:-500}"; pct="${RECON_CREDIT_STOP_PCT:-80}"
now="${RECON_NOW:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}"
[[ "$cap" =~ ^[1-9][0-9]*$ ]] || die "RECON_CREDIT_CAP must be a positive integer"
[[ "$pct" =~ ^[1-9][0-9]?$|^100$ ]] || die "RECON_CREDIT_STOP_PCT must be 1-100"
[[ "$now" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]+Z$ ]] || die "RECON_NOW must be ISO UTC"
month="${now:0:7}"; stop_at=$(( cap * pct / 100 ))

used() {
  [ -f "$ledger" ] || { echo 0; return; }
  awk -F'\t' -v m="$month" '
    $0 == "" { next }
    NF != 3 || $1 !~ /^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]+Z$/ || $2 !~ /^[1-9][0-9]*$/ { bad = 1; exit }
    substr($1, 1, 7) == m { s += $2 }
    END { if (bad) exit 1; print s + 0 }' "$ledger" || die "ledger is corrupt: $ledger"
}

case "${1:-}" in
  check)
    u="$(used)"; left=$(( stop_at - u )); [ "$left" -lt 0 ] && left=0
    echo "used=$u cap=$cap stop_at=$stop_at left=$left"
    [ "$u" -lt "$stop_at" ] || { echo "credits.sh: Firecrawl credits at the stop line; ask the Commander" >&2; exit 3; } ;;
  spend)
    n="${2:-}"; mission="${3:-}"
    [[ "$n" =~ ^[1-9][0-9]*$ ]] || die "amount must be a positive integer"
    [[ "$mission" =~ ^[A-Z]+-[0-9]+$ ]] || die "mission must look like SLTY-14"
    u="$(used)"; mkdir -p "$(dirname "$ledger")"
    printf '%s\t%s\t%s\n' "$now" "$n" "$mission" >> "$ledger"
    u=$(( u + n )); echo "recorded $n for $mission (used=$u stop_at=$stop_at)"
    [ "$u" -lt "$stop_at" ] || { echo "credits.sh: Firecrawl credits at the stop line; stop and ask the Commander" >&2; exit 3; } ;;
  *) die "usage: credits.sh check | spend <n> <MISSION>" ;;
esac
