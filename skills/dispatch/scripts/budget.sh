#!/usr/bin/env bash
# Dispatcher daily budget and run log (one line per run) in logs/dispatch.log, mirrored to the log issue on GitHub.
#   budget.sh check < comments.json -> breacher_left=N actions_left=N run_breacher=N run_actions=N escalated=yes|no mode=normal|sprint|express|express-sprint [drift=yes]
#                                    stdin: the log issue's comments as a JSON array of {body, createdAt}.
#                                    Only bodies that START with "[Overwatch] Dispatch run " count, parsed
#                                    with the same line rules (tabs or spaces between fields). Each counter
#                                    uses max(local, log issue) for today, so deleting or truncating the local
#                                    log never raises the budget. drift=yes when the two disagree.
#                                    Missing or invalid stdin -> exit 2 (no dispatch). The comments come from
#                                    `queue-github.sh trail <log issue>`.
#                                    exit 4 when no actions are left today (stop; escalate once)
#   budget.sh log <deferred> [OPS-N:agent:action:outcome[:dur=<s>:tok=<n|->:fix=<n|->:round=<n|->][:ord=<key>] ...]
#                                 -> appends this run's line and prints it; a malformed item or metric -> exit 2
#   budget.sh escalated           -> records that today's cap was escalated (once per day)
#   budget.sh issue               -> prints the log issue id, GH-<n> (DISPATCH_LOG_ISSUE in ops/dispatch.env)
# Eval lane (OPS-110), separate from the dispatch budget; caps from `caps.sh eval`:
#   budget.sh eval-check < comments.json -> cases_left=N breacher_left=N run_sentinel=N run_breacher=N [drift=yes]
#                                    stdin: the eval log issue's comments as [{body, createdAt}]. Only bodies
#                                    that START with "[Overwatch] Eval run " count; their first line must be
#                                    "<sentinel|breacher> <runId> passed=<p>/<n>" (n cases), dated by createdAt
#                                    in DISPATCH_NOW's offset. Counts use max(local, log issue) for today.
#                                    exit 3 when the kill switch (or legacy .stand-down) is on (checked first),
#                                    exit 4 when no cases are left today, exit 2 on bad input or a corrupt log.
#   budget.sh eval-log <sentinel|breacher> <cases> <passed> <runId>
#                                 -> appends "<ts>\tsuite=..\tcases=..\tpassed=..\trun=.." to EVAL_LOG
#                                    (default $FACTORY_ROOT/logs/evals.log) and prints it; bad args -> exit 2
#   budget.sh eval-issue          -> prints the eval log issue id, GH-<n> (EVAL_LOG_ISSUE in ops/dispatch.env)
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
    NF == 2 && $2 ~ /^\[Overwatch\] Auto-merged [A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+#[0-9]+$/ { next }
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
# trail -> same counts from the log issue's comments on stdin (fail closed).
trail() {
  local input lines
  [ -t 0 ] && die "check needs the log issue's comments as JSON on stdin"
  input="$(cat)"
  lines="$(jq -er --arg p "$PREFIX" '
    if type != "array" then error("not an array") else . end
    | [ .[] | if type != "object" then error("not a comment") else . end
        | (.body // "") | select(type == "string" and startswith($p))
        | ltrimstr($p) | gsub("^\\s+|\\s+$"; "") | gsub("\\s+"; "\t") ]
    | join("\n")' <<<"$input" 2>/dev/null)" || die "comments must be a JSON array of {body, createdAt}"
  count <(printf '%s\n' "$lines") || die "a dispatch run comment on the log issue is malformed"
}
min() { [ "$1" -lt "$2" ] && echo "$1" || echo "$2"; }
# cfg_issue KEY -> the issue id from ops/dispatch.env. Read KEY=VALUE only; never source the file.
cfg_issue() {
  local f id
  f="${FACTORY_ROOT:-$HOME/Builder}/ops/dispatch.env"
  [ -f "$f" ] || die "missing $f"
  id="$({ grep -E "^$1=" "$f" || true; } | tail -1 | cut -d= -f2- | tr -d '[:space:]')"
  [[ "$id" =~ ^[A-Z]+-[0-9]+$ ]] || die "$1 missing or bad in $f"
  echo "$id"
}

# --- Eval lane (OPS-110) ---
EVAL_PREFIX='[Overwatch] Eval run '
RUNID='^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$'
elog="${EVAL_LOG:-${FACTORY_ROOT:-$HOME/Builder}/logs/evals.log}"
# eval_count FILE -> "cases breacher_cases" for today; fails closed on any malformed line.
eval_count() {
  awk -F'\t' -v d="$today" -v ts="$TS" '
    $0 == "" { next }
    NF != 5 || $1 !~ ts || $2 !~ /^suite=(sentinel|breacher)$/ || $3 !~ /^cases=[0-9]+$/ || $4 !~ /^passed=[0-9]+$/ \
      || length($3) > 12 || length($4) > 13 || $5 !~ /^run=[A-Za-z0-9][A-Za-z0-9._-]*$/ || length($5) > 68 { bad = 1; exit }
    substr($4, 8) + 0 > substr($3, 7) + 0 { bad = 1; exit }
    substr($1, 1, 10) == d { c += substr($3, 7); if ($2 == "suite=breacher") b += substr($3, 7) }
    END { if (bad) exit 1; print c + 0, b + 0 }' "$1"
}
eval_used() {
  [ -f "$elog" ] || { echo "0 0"; return; }
  eval_count "$elog" || die "eval log is corrupt: $elog"
}
# eval_trail -> same counts from the eval log issue's comments on stdin (fail closed).
eval_trail() {
  local input tz off
  [ -t 0 ] && die "eval-check needs the eval log issue's comments as JSON on stdin"
  tz="${now:19}"; off=0
  if [ "$tz" != Z ]; then off=$(( (10#${tz:1:2} * 3600 + 10#${tz:3:2} * 60) * (${tz:0:1}1) )); fi
  input="$(cat)"
  jq -er --arg p "$EVAL_PREFIX" --arg d "$today" --argjson off "$off" '
    if type != "array" then error("not an array") else . end
    | [ .[] | if type != "object" then error("not a comment") else . end
        | select((.body | type) == "string" and (.body | startswith($p)))
        | (.createdAt
            | if type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\\.[0-9]+)?Z$") then . else error("bad createdAt") end
            | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601 + $off | todate[0:10]) as $day
        | (.body | ltrimstr($p) | split("\n")[0] | sub("\\s+$"; "")
            | capture("^(?<s>sentinel|breacher) (?<r>[A-Za-z0-9][A-Za-z0-9._-]{0,63}) passed=(?<p>[0-9]{1,6})/(?<n>[0-9]{1,6})$")
            // error("bad eval run line")) as $m
        | if ($m.p | tonumber) > ($m.n | tonumber) then error("passed > cases") else . end
        | select($day == $d) | {s: $m.s, n: ($m.n | tonumber)} ]
    | "\(map(.n) | add // 0) \(map(select(.s == "breacher") | .n) | add // 0)"' <<<"$input" 2>/dev/null \
    || die "comments must be a JSON array of {body, createdAt} with well-formed eval run lines"
}

case "${1:-}" in
  check)
    u="$(used)" || exit 2; read -r lb la lesc <<<"$u"
    r="$(trail)" || exit 2; read -r rb_ ra_ resc <<<"$r"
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
  issue) cfg_issue DISPATCH_LOG_ISSUE ;;
  eval-check)
    froot="${FACTORY_ROOT:-$HOME/Builder}"
    if [ -e "$froot/.kill-switch" ] || [ -e "$froot/.stand-down" ]; then echo "budget.sh: kill switch on, no evals" >&2; exit 3; fi
    read -r ers erb edc edb <<<"$(bash "$(dirname "$0")/caps.sh" eval)"
    u="$(eval_used)" || exit 2; read -r lc lb <<<"$u"
    r="$(eval_trail)" || exit 2; read -r rc_ rb_ <<<"$r"
    uc=$(( lc > rc_ ? lc : rc_ )); ub=$(( lb > rb_ ? lb : rb_ ))
    drift=""; if [ "$lc" -ne "$rc_" ] || [ "$lb" -ne "$rb_" ]; then drift=" drift=yes"; fi
    cl=$(( edc > uc ? edc - uc : 0 )); bl=$(min "$(( edb > ub ? edb - ub : 0 ))" "$cl")
    echo "cases_left=$cl breacher_left=$bl run_sentinel=$(min "$ers" "$cl") run_breacher=$(min "$erb" "$bl")$drift"
    [ "$cl" -gt 0 ] || { echo "budget.sh: daily eval case cap reached ($edc)" >&2; exit 4; } ;;
  eval-log)
    [ $# -eq 5 ] || die "usage: budget.sh eval-log <sentinel|breacher> <cases> <passed> <runId>"
    [[ "$2" =~ ^(sentinel|breacher)$ ]] || die "suite must be sentinel or breacher"
    [[ "$3" =~ ^[0-9]{1,6}$ && "$4" =~ ^[0-9]{1,6}$ ]] || die "cases and passed must be counts"
    [ $((10#$4)) -le $((10#$3)) ] || die "passed cannot exceed cases"
    [[ "$5" =~ $RUNID ]] || die "bad runId: $5"
    eval_used >/dev/null
    line="$(printf '%s\tsuite=%s\tcases=%s\tpassed=%s\trun=%s' "$now" "$2" "$((10#$3))" "$((10#$4))" "$5")"
    mkdir -p "$(dirname "$elog")"
    printf '%s\n' "$line" >> "$elog"
    printf '%s\n' "$line" ;;
  eval-issue) cfg_issue EVAL_LOG_ISSUE ;;
  *) die "usage: budget.sh check | log <deferred> [items] | escalated | issue | eval-check | eval-log <suite> <cases> <passed> <runId> | eval-issue" ;;
esac
