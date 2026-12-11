#!/usr/bin/env bash
# /approve gate: decides which tickets the Commander's approval moves Backlog -> Todo.
# Deterministic (jq only), no model judgment. Same pattern as route.sh and round.sh.
# Stdin: JSON array of tickets [{id, state, labels[]}] as the queue prints them (queue-github.sh show|tickets, reshaped by jq).
# Args:  one or more ticket ids (^[A-Z]+-[0-9]+$), or the single word "all".
# Out:   {approve: [ids], skip: [{id, reason}]}, reason: not-backlog|human|no-agent-ok|not-found
#        A ticket qualifies only if it is in Backlog, labeled agent-ok, and not labeled human.
#        "all" approves every qualifying ticket in the input; Backlog ones that fail are skipped
#        with a reason, tickets in other states are ignored.
# Exit 2 on bad usage or input (fail closed).
set -euo pipefail
die() { echo "approve-check.sh: $*" >&2; exit 2; }
[ $# -gt 0 ] || die "usage: approve-check.sh <GH-N>... | all"
if [ "$1" = all ]; then
  [ $# -eq 1 ] || die "'all' cannot be combined with ticket ids"
  mode=all; ids='[]'
else
  mode=ids
  for id in "$@"; do [[ "$id" =~ ^[A-Z]+-[0-9]+$ ]] || die "bad ticket id: $id"; done
  ids="$(printf '%s\n' "$@" | jq -R . | jq -cs 'reduce .[] as $i ([]; if index([$i]) then . else . + [$i] end)')"
fi

input="$(cat)"
[ -n "${input//[[:space:]]/}" ] || die "empty input"
jq -ec --arg mode "$mode" --argjson ids "$ids" '
  def valid: type == "object"
             and (.id | type) == "string" and (.id | test("^[A-Z]+-[0-9]+$"))
             and (.state | type) == "string"
             and (.labels | type) == "array" and all(.labels[]; type == "string");
  def has($l): (.labels | index($l)) != null;
  def reason: if .state != "Backlog" then "not-backlog"
              elif has("human") then "human"
              elif has("agent-ok") | not then "no-agent-ok"
              else null end;
  if type != "array" then error("not an array") else . end
  | if all(.[]; valid) then . else error("bad ticket") end
  | . as $tickets
  | (if $mode == "all" then [$tickets[] | select(.state == "Backlog") | {id, reason: reason}]
     else [$ids[] as $i | ([$tickets[] | select(.id == $i)] | first) as $t
           | {id: $i, reason: (if $t == null then "not-found" else ($t | reason) end)}] end)
  | {approve: [.[] | select(.reason == null) | .id], skip: [.[] | select(.reason != null)]}
' <<<"$input" 2>/dev/null || die "input must be a JSON array of {id, state, labels[]}"
