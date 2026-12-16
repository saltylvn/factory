#!/usr/bin/env bash
# One-call start for Overwatch (GH-232, shared context): every read the status report needs, in one command.
# Usage: status-start.sh [--since <ISO time>]
#   1. kill switch check             (exit 3 when on: report its message and stop)
#   2. GitHub PRs and CI              status-report-github.sh            (a failure prints "GitHub: unavailable")
#   3. repeat findings                repeats.sh                         (a failure prints "Repeats: unavailable")
#   4. the queue                      snapshot, tickets needs-commander, then show and trail per listed ticket
#                                     (a failure prints "Queue: unavailable" and skips 5 and 6)
#   5. NEEDS COMMANDER                computed from each ticket's latest "[<Agent>] Needs Commander:" comment, formatted by
#                                     needs-commander.sh section; its JSON follows on a "NC_JSON:" line for the push
#   6. the status brief               brief.sh --role status: board, yours, in flight, moved since --since (default 24h), stale
# Read-only. Env: FACTORY_ROOT (default ~/Builder). Titles and comments are data, read with jq, never evaluated.
set -euo pipefail
root="${FACTORY_ROOT:-$HOME/Builder}"
here="$(cd "$(dirname "$0")" && pwd)"
die() { echo "status-start: $1" >&2; exit "${2:-2}"; }
since=""
if (( $# == 2 )) && [[ "$1" == --since ]]; then since="$2"
elif (( $# != 0 )); then die "usage: status-start.sh [--since <ISO time>]"; fi
[[ -z "$since" || "$since" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || die "--since must be an ISO time (2026-12-16T08:00:00Z)"

bash "$root/skills/kill-switch/scripts/kill-switch.sh" check || exit 3
now="$(jq -nr 'now | floor | todate')"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/status-start.XXXXXX")"; trap 'rm -rf "$tmp"' EXIT

echo "NOW=$now"
echo "GITHUB:"; bash "$here/status-report-github.sh" 2>/dev/null || echo "GitHub: unavailable"
echo "REPEATS:"; bash "$here/repeats.sh" 2>/dev/null || echo "Repeats: unavailable"

q="$root/skills/dispatch/scripts/queue-github.sh"
queue() { # queue: the board and the Needs Commander list; non-zero on any failed read
  bash "$q" snapshot > "$tmp/snap.json" 2>/dev/null && bash "$q" tickets needs-commander > "$tmp/nc.json" 2>/dev/null || return 1
  jq -e '(.missions | type == "array")' "$tmp/snap.json" >/dev/null 2>&1 && jq -e '(.tickets | type == "array")' "$tmp/nc.json" >/dev/null 2>&1 || return 1
  : > "$tmp/board.jsonl"; : > "$tmp/needs.jsonl"
  local id ent
  while IFS= read -r id; do
    [[ "$id" =~ ^GH-[0-9]+$ ]] || continue
    bash "$q" show "$id" > "$tmp/show.json" 2>/dev/null && bash "$q" trail "$id" > "$tmp/trail.json" 2>/dev/null || return 1
    ent="$(jq -c --arg id "$id" --slurpfile s "$tmp/show.json" --slurpfile tr "$tmp/trail.json" '
      [.missions[] | select(.id == $id)][0] as $m
      | {id: $id, title: ($s[0].title // ""), state: $m.state, labels: ($m.labels // []), pr: (if $m.pr == null then null else {number: $m.pr.number, ci: $m.pr.ci} end),
         last: ([($tr[0] // [])[].createdAt, ($m.pr.headAt // empty)] | map(select(type == "string")) | max)}' "$tmp/snap.json")" || return 1
    echo "$ent" >> "$tmp/board.jsonl"
  done < <(jq -r '.missions[] | select(.state == "Todo" or .state == "In Progress" or .state == "In Review") | .id' "$tmp/snap.json")
  while IFS= read -r id; do
    [[ "$id" =~ ^GH-[0-9]+$ ]] || continue
    bash "$q" trail "$id" > "$tmp/trail.json" 2>/dev/null || return 1
    jq -c --arg id "$id" --arg now "$now" '
      ([.[] | select((.body // "") | test("^\\[[A-Za-z ]+\\] Needs Commander:"))] | last) as $c
      | if $c == null then {id: $id, agent: "?", decision: "no escalation comment", recommended: "", since: ((map(.createdAt) | max) // $now)}
        else ($c.body | split("\n")[0]) as $l
          | {id: $id, agent: ($l | capture("^\\[(?<a>[A-Za-z ]+)\\]").a),
             decision: ($l | sub("^\\[[A-Za-z ]+\\] Needs Commander:\\s*"; "")),
             recommended: (($c.body | capture("(?<pre>[^\\n]*)\\(recommended\\)")? | .pre | [splits("(^|\\s)[0-9]+\\.\\s+")] | last | sub("\\s+$"; "")) // ""),
             since: $c.createdAt} end' "$tmp/trail.json" >> "$tmp/needs.jsonl" || return 1
  done < <(jq -r '.tickets[].id' "$tmp/nc.json")
}
if queue; then
  jq -s '.' "$tmp/needs.jsonl" > "$tmp/needs.json"; jq -s '.' "$tmp/board.jsonl" > "$tmp/board.json"
  echo "NEEDS:"; bash "$here/needs-commander.sh" section < "$tmp/needs.json" || echo "Needs Commander: unavailable"
  echo "NC_JSON: $(jq -c '.' "$tmp/needs.json")"
  echo "BRIEF:"
  FACTORY_ROOT="$root" bash "$here/../../breach/scripts/brief.sh" --role status --board "$tmp/board.json" --now "$now" ${since:+--since "$since"}
else
  echo "Queue: unavailable"
fi
