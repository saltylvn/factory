#!/usr/bin/env bash
# Dispatch caps: prints "daily_breacher daily_actions run_breacher run_actions mode".
# Normal:  6 20 2 5 normal.
# Sprint:  values from ops/sprint.env while today <= SPRINT_UNTIL (YYYY-MM-DD), each clamped to
#          a hard ceiling (25 60 4 8) so a bad edit can never remove the caps.
# Anything missing, malformed or expired -> normal (fail closed to the lower caps).
# Express (OPS-85): when today's latest "MODE=" line in the run log (written by mode.sh) says express,
#          each cap is the higher of the above and 10 20 3 5, and the label gets "express" in front
#          (express, express-sprint). No MODE line today, or anything else -> guarded: the caps above, unchanged.
# Env: FACTORY_ROOT (default ~/Builder), DISPATCH_LOG (default $FACTORY_ROOT/logs/dispatch.log),
#      DISPATCH_NOW (ISO date-time, tests).
#
# caps.sh eval (OPS-110): prints "run_sentinel run_breacher daily_cases daily_breacher" for the eval lane,
#          separate from dispatch. Defaults 15 3 30 3. Optional EVAL_RUN_SENTINEL, EVAL_RUN_BREACHER,
#          EVAL_DAILY_CASES, EVAL_DAILY_BREACHER in ops/sprint.env (any date) are clamped to hard ceilings
#          20 3 40 5; any present but malformed value -> all defaults (fail closed).
set -euo pipefail
root="${FACTORY_ROOT:-$HOME/Builder}"; f="$root/ops/sprint.env"

# Read KEY=VALUE lines only; never source the file.
val() { { grep -E "^$1=" "$f" || true; } | tail -1 | cut -d= -f2- | tr -d '[:space:]'; }

if [ "${1:-}" = eval ]; then
  defaults="15 3 30 3"
  [ -f "$f" ] || { echo "$defaults"; exit 0; }
  out=""
  for kv in RUN_SENTINEL:15:20 RUN_BREACHER:3:3 DAILY_CASES:30:40 DAILY_BREACHER:3:5; do
    IFS=: read -r k d hi <<<"$kv"
    if grep -qE "^EVAL_$k=" "$f"; then
      v="$(val "EVAL_$k")"
      [[ "$v" =~ ^[0-9]{1,6}$ ]] || { echo "caps.sh: EVAL_$k not an integer, using default eval caps" >&2; echo "$defaults"; exit 0; }
      v=$((10#$v)); [ "$v" -le "$hi" ] || v="$hi"
    else v="$d"; fi
    out="$out $v"
  done
  echo "${out# }"; exit 0
fi
now="${DISPATCH_NOW:-$(date +%Y-%m-%dT%H:%M:%S%z)}"; today="${now:0:10}"
log="${DISPATCH_LOG:-$root/logs/dispatch.log}"
mode=guarded
if [ -f "$log" ]; then
  mode="$(awk -F'\t' -v d="$today" 'NF == 2 && substr($1, 1, 10) == d && $2 ~ /^MODE=/ { m = substr($2, 6) } END { print m }' "$log")"
  [ "$mode" = express ] || mode=guarded
fi
out() { # out db da rb ra label -> applies Express on top, prints, exits
  if [ "$mode" = express ]; then
    set -- "$(max "$1" 10)" "$(max "$2" 20)" "$(max "$3" 3)" "$(max "$4" 5)" "express$([ "$5" = sprint ] && echo -sprint)"
  fi
  echo "$1 $2 $3 $4 $5"; exit 0; }
max() { [ "$1" -ge "$2" ] && echo "$1" || echo "$2"; }
normal() { out 6 20 2 5 normal; }
[ -f "$f" ] || normal

until_d="$(val SPRINT_UNTIL)"
[[ "$until_d" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || { echo "caps.sh: SPRINT_UNTIL missing or bad, using normal caps" >&2; normal; }
[[ ! "$today" > "$until_d" ]] || normal

clamp() { local v="$1" hi="$2"; [[ "$v" =~ ^[0-9]+$ ]] || { echo "bad"; return; }; [ "$v" -le "$hi" ] && echo "$v" || echo "$hi"; }
db=$(clamp "$(val DAILY_BREACHER)" 25); da=$(clamp "$(val DAILY_ACTIONS)" 60)
rb=$(clamp "$(val RUN_BREACHER)" 4);   ra=$(clamp "$(val RUN_ACTIONS)" 8)
for v in "$db" "$da" "$rb" "$ra"; do [ "$v" != bad ] || { echo "caps.sh: sprint.env value not an integer, using normal caps" >&2; normal; }; done
out "$db" "$da" "$rb" "$ra" sprint
