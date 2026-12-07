#!/usr/bin/env bash
# Dispatcher daily budget and run log (one line per run) in logs/dispatch.log.
#   budget.sh check               -> breacher_left=N actions_left=N run_breacher=N run_actions=N escalated=yes|no mode=normal|sprint
#                                    exit 4 when no actions are left today (stop; escalate once)
#   budget.sh log <deferred> [SLTY-N:agent:action:outcome ...]   -> appends this run's line
#   budget.sh escalated           -> records that today's cap was escalated (once per day)
# "Today" is the local date of DISPATCH_NOW. Env: DISPATCH_LOG (default ~/Builder/logs/dispatch.log),
# DISPATCH_DAILY_BREACHER, DISPATCH_DAILY_ACTIONS (defaults from caps.sh: 6/20, or the sprint values),
# DISPATCH_NOW (tests), FACTORY_ROOT. Exit 2 = bad usage/input.
set -euo pipefail
die() { echo "budget.sh: $*" >&2; exit 2; }
log="${DISPATCH_LOG:-$HOME/Builder/logs/dispatch.log}"
now="${DISPATCH_NOW:-$(date +%Y-%m-%dT%H:%M:%S%z)}"
read -r cdb cda crb cra mode <<<"$(DISPATCH_NOW="$now" bash "$(dirname "$0")/caps.sh")"
maxb="${DISPATCH_DAILY_BREACHER:-$cdb}"; maxa="${DISPATCH_DAILY_ACTIONS:-$cda}"
TS='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}([+-][0-9]{4}|Z)$'
ITEM='^[A-Z]+-[0-9]+:(breacher|sentinel|recon|none):(build|fix|review|intel|escalate):(ok|failed)$'
[[ "$maxb" =~ ^[0-9]+$ && "$maxa" =~ ^[0-9]+$ ]] || die "daily caps must be integers"
[[ "$now" =~ $TS ]] || die "DISPATCH_NOW must be ISO with offset"
today="${now:0:10}"

# used -> "breacher actions escalated" for today; fails closed on any malformed line.
used() {
  [ -f "$log" ] || { echo "0 0 no"; return; }
  awk -F'\t' -v d="$today" -v ts="$TS" -v item="$ITEM" '
    $0 == "" { next }
    $1 !~ ts { bad = 1; exit }
    NF == 2 && $2 == "event=cap-reached" { if (substr($1, 1, 10) == d) esc = "yes"; next }
    NF != 4 || $2 !~ /^actions=[0-9]+$/ || $3 !~ /^deferred=[0-9]+$/ { bad = 1; exit }
    {
      n = 0
      if ($4 != "-") { k = split($4, it, ","); for (i = 1; i <= k; i++) { if (it[i] !~ item) { bad = 1; exit } n++; if (it[i] ~ /:breacher:/ && substr($1, 1, 10) == d) b++ } }
      if (n != substr($2, 9) + 0) { bad = 1; exit }
      if (substr($1, 1, 10) == d) a += n
    }
    END { if (bad) exit 1; print b + 0, a + 0, (esc ? esc : "no") }' "$log" || die "run log is corrupt: $log"
}
min() { [ "$1" -lt "$2" ] && echo "$1" || echo "$2"; }

case "${1:-}" in
  check)
    u="$(used)" || exit 2; read -r ub ua esc <<<"$u"
    bl=$(( maxb > ub ? maxb - ub : 0 )); al=$(( maxa > ua ? maxa - ua : 0 ))
    rb=$(min "$(min "$bl" "$al")" "$crb"); ra=$(min "$al" "$cra")
    echo "breacher_left=$bl actions_left=$al run_breacher=$rb run_actions=$ra escalated=$esc mode=$mode"
    [ "$al" -gt 0 ] || { echo "budget.sh: daily action cap reached ($maxa)" >&2; exit 4; } ;;
  log)
    d="${2:-}"; [[ "$d" =~ ^[0-9]+$ ]] || die "deferred must be a count"
    shift 2 || shift $#
    for i in "$@"; do [[ "$i" =~ $ITEM ]] || die "bad item: $i"; done
    used >/dev/null
    list="-"; [ $# -gt 0 ] && list="$(IFS=,; echo "$*")"
    mkdir -p "$(dirname "$log")"
    printf '%s\tactions=%s\tdeferred=%s\t%s\n' "$now" "$#" "$d" "$list" >> "$log" ;;
  escalated)
    used >/dev/null; mkdir -p "$(dirname "$log")"
    printf '%s\tevent=cap-reached\n' "$now" >> "$log" ;;
  *) die "usage: budget.sh check | log <deferred> [items] | escalated" ;;
esac
