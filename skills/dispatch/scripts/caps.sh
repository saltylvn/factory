#!/usr/bin/env bash
# Dispatch caps: prints "daily_breacher daily_actions run_breacher run_actions mode".
# Normal:  6 20 2 5 normal.
# Sprint:  values from ops/sprint.env while today <= SPRINT_UNTIL (YYYY-MM-DD), each clamped to
#          a hard ceiling (25 60 4 8) so a bad edit can never remove the caps.
# Anything missing, malformed or expired -> normal (fail closed to the lower caps).
# Env: FACTORY_ROOT (default ~/Builder), DISPATCH_NOW (ISO date-time, tests).
set -euo pipefail
root="${FACTORY_ROOT:-$HOME/Builder}"; f="$root/ops/sprint.env"
now="${DISPATCH_NOW:-$(date +%Y-%m-%dT%H:%M:%S%z)}"; today="${now:0:10}"
normal() { echo "6 20 2 5 normal"; exit 0; }
[ -f "$f" ] || normal

# Read KEY=VALUE lines only; never source the file.
val() { { grep -E "^$1=" "$f" || true; } | tail -1 | cut -d= -f2- | tr -d '[:space:]'; }
until_d="$(val SPRINT_UNTIL)"
[[ "$until_d" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || { echo "caps.sh: SPRINT_UNTIL missing or bad, using normal caps" >&2; normal; }
[[ ! "$today" > "$until_d" ]] || normal

clamp() { local v="$1" hi="$2"; [[ "$v" =~ ^[0-9]+$ ]] || { echo "bad"; return; }; [ "$v" -le "$hi" ] && echo "$v" || echo "$hi"; }
db=$(clamp "$(val DAILY_BREACHER)" 25); da=$(clamp "$(val DAILY_ACTIONS)" 60)
rb=$(clamp "$(val RUN_BREACHER)" 4);   ra=$(clamp "$(val RUN_ACTIONS)" 8)
for v in "$db" "$da" "$rb" "$ra"; do [ "$v" != bad ] || { echo "caps.sh: sprint.env value not an integer, using normal caps" >&2; normal; }; done
echo "$db $da $rb $ra sprint"
