#!/usr/bin/env bash
# Dispatcher daily budget and run log (one line per run) in logs/dispatch.log, mirrored to Linear.
#   budget.sh check < comments.json -> breacher_left=N actions_left=N run_breacher=N run_actions=N escalated=yes|no mode=normal|sprint|express|express-sprint [drift=yes]
#                                    stdin: the log issue's comments as a JSON array of {body, createdAt}.
#                                    Only bodies that START with "[Overwatch] Dispatch run " count, parsed
#                                    with the same line rules (tabs or spaces between fields). Each counter
#                                    uses max(local, Linear) for today, so deleting or truncating the local
#                                    log never raises the budget. drift=yes when the two disagree.
#                                    Missing or invalid stdin -> exit 2 (no Linear, no dispatch).
#                                    exit 4 when no actions are left today (stop; escalate once)
#   budget.sh log <deferred> [OPS-N:agent:action:outcome[:dur=<s>:tok=<n|->:fix=<n|->:round=<n|->][:ord=<key>] ...]
#                                 -> appends this run's line and prints it; a malformed item or metric -> exit 2
#   budget.sh escalated           -> records that today's cap was escalated (once per day)
#   budget.sh issue               -> prints the Linear log issue id (DISPATCH_LOG_ISSUE in ops/dispatch.env)
# "Today" is the local date of DISPATCH_NOW. Env: DISPATCH_LOG (default ~/Builder/logs/dispatch.log),
# DISPATCH_DAILY_BREACHER, DISPATCH_DAILY_ACTIONS (defaults from caps.sh: 6/20, or the sprint/express values),
# MODE lines (mode.sh, one per run) are skipped when counting.
# DISPATCH_NOW (tests), FACTORY_ROOT. Exit 2 = bad usage/input.
set -euo pipefail
die() { echo "budget.sh: $*" >&2; exit 2; }
log="${DISPATCH_LOG:-$HOME/Builder/logs/dispatch.log}"
now="${DISPATCH_NOW:-$(date +%Y-%m-%dT%H:%M:%S%z)}"
read -r cdb cda crb cra mode <<<"$(DISPATCH_NOW="$now" DISPATCH_LOG="$log" bash "$(dirname "$0")/caps.sh")"
maxb="${DISPATCH_DAILY_BREACHER:-$cdb}"; maxa="${DISPATCH_DAILY_ACTIONS:-$cda}"
TS='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}([+-][0-9]{4}|Z)$'
# Item rule (with Team checks and optional metrics) lives in item-rule.sh, shared with metrics.sh.
# shellcheck source=item-rule.sh
source "$(dirname "$0")/item-rule.sh"
[[ "$maxb" =~ ^[0-9]+$ && "$maxa" =~ ^[0-9]+$ ]] || die "daily caps must be integers"
[[ "$now" =~ $TS ]] || die "DISPATCH_NOW must be ISO with offset"
today="${now:0:10}"

PREFIX='[Overwatch] Dispatch run '

# count FILE -> "breacher actions escalated" for today; fails closed on any malformed line.
count() {
  awk -F'\t' -v d="$today" -v ts="$TS" -v item="$ITEM" '
    $0 == "" { next }
    $1 !~ ts { bad = 1; exit }
    NF == 2 && $2 == "event=cap-reached" { if (substr($1, 1, 10) == d) esc = "yes"; next }
    NF == 2 && $2 ~ /^MODE=(guarded|express)$/ { next }
    NF != 4 || $2 !~ /^actions=[0-9]+$/ || $3 !~ /^deferred=[0-9]+$/ { bad = 1; exit }
    {
      n = 0
      if ($4 != "-") { k = split($4, it, ","); for (i = 1; i <= k; i++) { if (it[i] !~ item) { bad = 1; exit } n++; if (it[i] ~ /:breacher:/ && substr($1, 1, 10) == d) b++ } }
      if (n != substr($2, 9) + 0) { bad = 1; exit }
      if (substr($1, 1, 10) == d) a += n
    }
    END { if (bad) exit 1; print b + 0, a + 0, (esc ? esc : "no") }' "$1"
}
used() {
  [ -f "$log" ] || { echo "0 0 no"; return; }
  count "$log" || die "run log is corrupt: $log"
}
# linear -> same counts from the log issue's comments on stdin (fail closed).
linear() {
  local input lines
  [ -t 0 ] && die "check needs the log issue's comments as JSON on stdin"
  input="$(cat)"
  lines="$(jq -er --arg p "$PREFIX" '
    if type != "array" then error("not an array") else . end
    | [ .[] | if type != "object" then error("not a comment") else . end
        | (.body // "") | select(type == "string" and startswith($p))
        | ltrimstr($p) | gsub("^\\s+|\\s+$"; "") | gsub("\\s+"; "\t") ]
    | join("\n")' <<<"$input" 2>/dev/null)" || die "comments must be a JSON array of {body, createdAt}"
  count <(printf '%s\n' "$lines") || die "a Linear dispatch run comment is malformed"
}
min() { [ "$1" -lt "$2" ] && echo "$1" || echo "$2"; }

case "${1:-}" in
  check)
    u="$(used)" || exit 2; read -r lb la lesc <<<"$u"
    r="$(linear)" || exit 2; read -r rb_ ra_ resc <<<"$r"
    ub=$(( lb > rb_ ? lb : rb_ )); ua=$(( la > ra_ ? la : ra_ ))
    esc=no; if [ "$lesc" = yes ] || [ "$resc" = yes ]; then esc=yes; fi
    drift=""; if [ "$lb" -ne "$rb_" ] || [ "$la" -ne "$ra_" ]; then drift=" drift=yes"; fi
    bl=$(( maxb > ub ? maxb - ub : 0 )); al=$(( maxa > ua ? maxa - ua : 0 ))
    rb=$(min "$(min "$bl" "$al")" "$crb"); ra=$(min "$al" "$cra")
    echo "breacher_left=$bl actions_left=$al run_breacher=$rb run_actions=$ra escalated=$esc mode=$mode$drift"
    [ "$al" -gt 0 ] || { echo "budget.sh: daily action cap reached ($maxa)" >&2; exit 4; } ;;
  log)
    d="${2:-}"; [[ "$d" =~ ^[0-9]+$ ]] || die "deferred must be a count"
    shift 2 || shift $#
    for i in "$@"; do [[ "$i" =~ $ITEM ]] || die "bad item: $i"; done
    used >/dev/null
    list="-"; [ $# -gt 0 ] && list="$(IFS=,; echo "$*")"
    line="$(printf '%s\tactions=%s\tdeferred=%s\t%s' "$now" "$#" "$d" "$list")"
    mkdir -p "$(dirname "$log")"
    printf '%s\n' "$line" >> "$log"
    printf '%s\n' "$line" ;;
  escalated)
    used >/dev/null; mkdir -p "$(dirname "$log")"
    printf '%s\tevent=cap-reached\n' "$now" >> "$log" ;;
  issue)
    # Read KEY=VALUE only; never source the file.
    f="${FACTORY_ROOT:-$HOME/Builder}/ops/dispatch.env"
    [ -f "$f" ] || die "missing $f"
    id="$({ grep -E '^DISPATCH_LOG_ISSUE=' "$f" || true; } | tail -1 | cut -d= -f2- | tr -d '[:space:]')"
    [[ "$id" =~ ^[A-Z]+-[0-9]+$ ]] || die "DISPATCH_LOG_ISSUE missing or bad in $f"
    echo "$id" ;;
  *) die "usage: budget.sh check | log <deferred> [items] | escalated | issue" ;;
esac
