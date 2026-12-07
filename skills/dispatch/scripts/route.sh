#!/usr/bin/env bash
# Dispatcher routing: board snapshot JSON on stdin -> {actions, deferred} on stdout.
# Deterministic (jq only), no model judgment. Implements the routing table in
# playbook/patterns/agent-comms.md. Comment text is never read: only state, labels,
# CI and PR reviews that START with "[Sentinel] Round N/3 · VERDICT".
# Snapshot: {missions: [{id, state, labels[], comments[], pr: null | {ci: green|red|pending|none,
#            headAt, reviews: [{body, at}]}}]}
# Action: {mission, agent: breacher|sentinel|recon|none, action: build|fix|review|intel|escalate, reason}
# Caps: at most 2 breacher actions and 5 actions per run; the rest are listed in deferred.
# Exit 3 = stand down active (routes nothing), 2 = bad input.
set -euo pipefail
standdown="${FACTORY_ROOT:-$HOME/Builder}/.stand-down"
if [ -e "$standdown" ]; then echo '{"actions":[],"deferred":[]}'; echo "route.sh: stand down active" >&2; exit 3; fi

jq -ec --argjson maxb 2 --argjson maxall 5 '
  def valid: (.id | type) == "string" and (.id | test("^[A-Z]+-[0-9]+$"))
             and (.state | type) == "string" and (.labels | type) == "array";
  def num: .id | split("-")[1] | tonumber;
  def has($l): (.labels | index($l)) != null;
  def last_sentinel: [(.pr.reviews // [])[]
      | (.body | capture("^\\[Sentinel\\] Round (?<r>[0-9]+)/3 · (?<v>APPROVE|CHANGES|ESCALATE)")) as $m
      | {round: ($m.r | tonumber), verdict: $m.v, at}] | sort_by(.at) | last;
  def act($agent; $action; $reason; $rank): {mission: .id, agent: $agent, action: $action, reason: $reason, rank: $rank, n: num};
  def route:
    if (.state | IN("Todo", "In Progress", "In Review") | not) or has("human") then empty
    else last_sentinel as $s
    | if $s != null and $s.round >= 3 and $s.verdict != "APPROVE" then act("none"; "escalate"; "round 3/3 without approval"; 0)
      elif has("needs-intel") then act("recon"; "intel"; "needs-intel"; 1)
      elif has("agent-ok") | not then empty
      elif .state == "Todo" then act("breacher"; "build"; "green light"; 4)
      elif .state == "In Review" and .pr != null then
        if .pr.ci == "red" then act("breacher"; "fix"; "CI red"; 3)
        elif .pr.ci != "green" then empty
        elif $s == null or (.pr.headAt > $s.at) then act("sentinel"; "review"; "CI green, no verdict on head"; 2)
        elif $s.verdict == "CHANGES" then act("breacher"; "fix"; "Sentinel round \($s.round)/3: changes"; 3)
        else empty end
      else empty end
    end;
  if type != "object" or (.missions | type) != "array" then error("bad snapshot") else . end
  | if all(.missions[]; valid) then . else error("bad mission") end
  | [.missions[] | route] | sort_by(.rank, .n)
  | reduce .[] as $a ({actions: [], deferred: [], b: 0};
      if (.actions | length) >= $maxall or ($a.agent == "breacher" and .b >= $maxb)
      then .deferred += [$a.mission]
      else .actions += [$a | del(.rank, .n)] | .b += (if $a.agent == "breacher" then 1 else 0 end) end)
  | del(.b)' 2>/dev/null || { echo "route.sh: input must be a board snapshot {missions:[...]}" >&2; exit 2; }
