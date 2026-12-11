#!/usr/bin/env bash
# Dispatcher routing: board snapshot JSON on stdin -> {actions, deferred} on stdout.
# Deterministic (jq only), no model judgment. Implements the routing table in
# playbook/patterns/agent-comms.md. Comment text is never read: only state, labels,
# CI and PR reviews that START with "[Sentinel] Round N/3 · VERDICT".
# Snapshot (queue-github.sh snapshot): {missions: [{id, state, labels[], blockedBy[], project, pr: null | {ci: green|red|pending|none|unavailable,
#            headAt, number, headSha, reviews: [{body, at}]}}]}
# blockedBy: ids of blockers that are not Done. Required on Todo tickets (fail closed): a Todo
# ticket with any open blocker is not built and is listed in "blocked" (caps don't apply).
# Action: {mission, agent: breacher|sentinel|team-alpha|team-bravo|recon|none,
#          action: build|fix|review|check|research|escalate, reason}
# Research (OPS-72): a ticket labelled needs-research or needs-intel (the old name, kept until the label is
# renamed; both -> one action) goes to recon with action research; reason is the label found.
# ROUTE_RESEARCH_LABELS=<csv>: the research labels that exist in the workspace (the dispatcher's preflight;
# unset = both). Only those route. Set but empty -> no research at all (fail closed): one line on stderr and
# "<now>\tevent=no-research-label" in logs/dispatch-events.log; all other routing continues.
# A review is three actions, in order: team-alpha check, team-bravo check (read-only Sentinel
# Teams, run in parallel), then sentinel review (merges their findings into one verdict).
# Caps: at most 2 breacher actions and 5 actions per run, or the sprint ceiling from caps.sh
# (ROUTE_MAX_BREACHER/ROUTE_MAX_ACTIONS may lower them); the rest are listed in deferred.
# Each Team run counts as one action; a review that does not fit whole is deferred whole.
# Second pass in the same run: ROUTE_EXCLUDE=<mission:action,...> lists the actions already taken this
# run; each one is never routed again and counts against the caps (build/fix as Breacher).
# ROUTE_ONLY=<action,...> keeps only those actions (others are dropped, not deferred: next run).
# Off repos (OPS-85): every mission needs "project" (the project name; missing -> exit 2). One that maps (ops/projects.tsv) to a repo set to off in
# logs/dispatch-settings (written by mode.sh at the start of each run) gets no action at all: not routed,
# deferred or blocked. No settings file -> nothing is dropped.
# Priority order (OPS-105), applied to every action before the caps, so caps cut the lowest-priority work:
# projectPriority (the GitHub queue has none), then the nearest dueDate (YYYY-MM-DD...), then priority (ticket),
# then the action rank (escalate, research, review, fix, build), then the oldest ticket (lowest number).
# Priorities are 1 Urgent .. 4 Low, as a number or {value, name}; 0, missing or malformed = No
# priority, which sorts last, as does a missing or malformed due date (never exit 2 for these fields).
# Each action carries "order": p<1-4|->.d<YYYYMMDD|->.t<1-4|-> (Team checks carry their review's key);
# the dispatcher logs it as the item suffix :ord=<order> (item-rule.sh).
# Fix loop (OPS-150): an In Review mission's "pr" also needs "number" (integer >= 1) and "headSha" (40 lowercase
# hex); missing or malformed -> exit 2. Before printing a fix (trigger "ci" for red CI, "changes" for a Sentinel
# CHANGES verdict), route reads logs/fix-ledger.tsv (next to DISPATCH_LOG, through fix-ledger.sh; a malformed
# line -> exit 2). The PR is "<github_repo>#<number>", github_repo from ops/projects.tsv for the mission's project
# (not in the registry -> escalate "no-repo"). Key = ticket + PR + headSha + trigger:
#   same key recorded under 2 hours ago (DISPATCH_NOW) -> no action (a fix is in flight);
#   same key recorded 2 hours ago or more               -> escalate, reason "no-progress:<sha7>" (nothing pushed);
#   3 or more rounds (distinct keys) for the PR          -> escalate, reason "fix-cap-3/3";
#   else fix. CI and review fixes count together. Sentinel's round 3/3 escalation is checked first, unchanged.
# The dispatcher records the round (fix-ledger.sh record) before Breacher starts. ROUTE_EXCLUDE/ROUTE_ONLY apply
# to the result as to any action (an excluded fix stays excluded; ROUTE_ONLY=review drops these escalations).
# ci "unavailable" (GH-213: the failed runs never started a step, e.g. the Actions billing block) is no CI: no fix,
# the Team checks and the review are routed; merge-gate.sh still needs CI green, so a merge stays the Commander's call.
# Exit 3 = kill switch on (routes nothing), 2 = bad input.
set -euo pipefail
# Fail closed: the legacy .stand-down flag counts as on too (alias release).
froot="${FACTORY_ROOT:-$HOME/Builder}"
if [ -e "$froot/.kill-switch" ] || [ -e "$froot/.stand-down" ]; then
  echo '{"actions":[],"deferred":[],"blocked":[]}'; echo "route.sh: kill switch on" >&2; exit 3
fi

# Per-run caps can only be lowered (the daily budget passes what is left), never raised.
read -r _ _ capb capall _ <<<"$(bash "$(dirname "$0")/caps.sh")"
maxb="${ROUTE_MAX_BREACHER:-$capb}"; maxall="${ROUTE_MAX_ACTIONS:-$capall}"
[[ "$maxb" =~ ^[0-9]+$ && "$maxall" =~ ^[0-9]+$ ]] || { echo "route.sh: ROUTE_MAX_* must be integers" >&2; exit 2; }
[ "$maxb" -le "$capb" ] || maxb=$capb; [ "$maxall" -le "$capall" ] || maxall=$capall

# Project names whose repo is off (JSON array).
sf="$(dirname "${DISPATCH_LOG:-$froot/logs/dispatch.log}")/dispatch-settings"; off='[]'
if [ -f "$sf" ] && [ -f "$froot/ops/projects.tsv" ]; then
  off="$(awk -F'\t' 'FNR == NR { if ($0 ~ /^REPO / && split($0, w, " ") == 3 && w[3] == "off") o[tolower(w[2])] = 1; next }
    !/^#/ && tolower($2) in o { print $1 }' "$sf" "$froot/ops/projects.tsv" | jq -Rnc '[inputs]')"
fi
# Fix ledger (validated by fix-ledger.sh, fail closed), the clock, and project -> github_repo.
now="${DISPATCH_NOW:-$(date +%Y-%m-%dT%H:%M:%S%z)}"
[[ "$now" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}([+-][0-9]{4}|Z)$ ]] || { echo "route.sh: DISPATCH_NOW must be ISO with offset" >&2; exit 2; }
ledger="$(bash "$(dirname "$0")/fix-ledger.sh" json)" || { echo "route.sh: fix ledger is malformed" >&2; exit 2; }
repos='{}'
if [ -f "$froot/ops/projects.tsv" ]; then
  repos="$(awk -F'\t' '!/^#/ && NF >= 2 { print $1 "\t" $2 }' "$froot/ops/projects.tsv" \
    | jq -Rnc '[inputs | split("\t") | {key: .[0], value: .[1]}] | from_entries')"
fi
ACT='(build|fix|review|check|research|intel|escalate)'   # check: a Team's part of a review group; intel: old name of research
rl="${ROUTE_RESEARCH_LABELS-needs-research,needs-intel}"
[[ -z "$rl" || "$rl" =~ ^needs-(research|intel)(,needs-(research|intel))?$ ]] \
  || { echo "route.sh: ROUTE_RESEARCH_LABELS must be needs-research and/or needs-intel" >&2; exit 2; }
if [ -z "$rl" ]; then
  elog="$(dirname "${DISPATCH_LOG:-$froot/logs/dispatch.log}")/dispatch-events.log"
  mkdir -p "$(dirname "$elog")"
  printf '%s\tevent=no-research-label\n' "${DISPATCH_NOW:-$(date +%Y-%m-%dT%H:%M:%S%z)}" >> "$elog"
  echo "route.sh: neither needs-research nor needs-intel exists in the workspace; no research routed" >&2
fi
excl="${ROUTE_EXCLUDE:-}"; only="${ROUTE_ONLY:-}"
[[ -z "$excl" || "$excl" =~ ^[A-Z]+-[0-9]+:$ACT(,[A-Z]+-[0-9]+:$ACT)*$ ]] \
  || { echo "route.sh: ROUTE_EXCLUDE must be <mission:action,...>" >&2; exit 2; }
[[ -z "$only" || "$only" =~ ^$ACT(,$ACT)*$ ]] || { echo "route.sh: ROUTE_ONLY must be <action,...>" >&2; exit 2; }
excl="$(sed -E 's/:intel(,|$)/:research\1/g' <<<"$excl")"; only="$(sed -E 's/(^|,)intel(,|$)/\1research\2/g' <<<"$only")"
taken=0; takenb=0
if [ -n "$excl" ]; then
  IFS=, read -ra items <<<"$excl"
  for i in "${items[@]}"; do taken=$((taken+1)); case "${i#*:}" in build|fix) takenb=$((takenb+1)) ;; esac; done
fi
maxb=$(( maxb > takenb ? maxb - takenb : 0 )); maxall=$(( maxall > taken ? maxall - taken : 0 ))

jq -ec --arg rl "$rl" --argjson off "$off" --argjson ledger "$ledger" --argjson repos "$repos" --arg now "$now" --argjson maxb "$maxb" --argjson maxall "$maxall" --arg excl "$excl" --arg only "$only" '
  def valid: (.id | type) == "string" and (.id | test("^[A-Z]+-[0-9]+$"))
             and (.state | type) == "string" and (.labels | type) == "array"
             and (if .state == "Todo" then (.blockedBy | type) == "array" else (.blockedBy | type) | IN("array", "null") end)
             and all((.blockedBy // [])[]; type == "string" and test("^[A-Z]+-[0-9]+$"))
             and (.project | type) == "string"
             and (if .state == "In Review" and .pr != null
                  then (.pr | type) == "object" and (.pr.number | type) == "number" and .pr.number >= 1 and (.pr.number | floor) == .pr.number
                       and (.pr.headSha | type) == "string" and (.pr.headSha | test("^[0-9a-f]{40}$"))
                  else true end);
  def epoch: (.[0:19] + "Z" | fromdateiso8601)
      - (if .[19:] == "Z" then 0 else ((.[20:22] | tonumber) * 3600 + (.[22:24] | tonumber) * 60) * (if .[19:20] == "-" then -1 else 1 end) end);
  def num: .id | split("-")[1] | tonumber;
  def has($l): (.labels | index($l)) != null;
  def research_label: first(("needs-research", "needs-intel") as $l
      | select(has($l) and (($rl | split(",") | index([$l])) != null)) | $l) // null;
  def last_sentinel: [(.pr.reviews // [])[]
      | (.body | capture("^\\[Sentinel\\] Round (?<r>[0-9]+)/3 · (?<v>APPROVE|CHANGES|ESCALATE)")) as $m
      | {round: ($m.r | tonumber), verdict: $m.v, at}] | sort_by(.at) | last;
  def prio: (if type == "object" then .value else . end) | if type == "number" and . >= 1 and . <= 4 and floor == . then . else null end;
  def due: if type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}") then .[0:10] | gsub("-"; "") else null end;
  def key: {p: (.projectPriority | prio), d: (.dueDate | due), t: (.priority | prio)};
  def act($agent; $action; $reason; $rank): key as $k
      | {mission: .id, agent: $agent, action: $action, reason: $reason,
         order: "p\($k.p // "-").d\($k.d // "-").t\($k.t // "-")",
         sort: [($k.p // 5), ($k.d // "99999999"), ($k.t // 5), $rank, num]};
  def fix($trigger; $reason): . as $m | $repos[$m.project] as $repo
      | if $repo == null then act("none"; "escalate"; "no-repo"; 0)
        else "\($repo)#\($m.pr.number)" as $p | $m.pr.headSha as $h
        | [$ledger[] | select(.pr == $p)] as $l
        | ([$l[] | select(.ticket == $m.id and .headSha == $h and .trigger == $trigger) | .at | epoch] | min) as $at
        | ([$l[] | "\(.ticket) \(.headSha) \(.trigger)"] | unique | length) as $rounds
        | if $at != null and ($now | epoch) - $at < 7200 then empty
          elif $at != null then act("none"; "escalate"; "no-progress:\($h[0:7])"; 0)
          elif $rounds >= 3 then act("none"; "escalate"; "fix-cap-3/3"; 0)
          else act("breacher"; "fix"; $reason; 3) end
        end;
  def review($reason): act("sentinel"; "review"; $reason; 2)
      | .group = [(.agent = "team-alpha" | .action = "check"), (.agent = "team-bravo" | .action = "check"), .];
  def route:
    if (.state | IN("Todo", "In Progress", "In Review") | not) or has("human") then empty
    else last_sentinel as $s
    | if $s != null and $s.round >= 3 and $s.verdict != "APPROVE" then act("none"; "escalate"; "round 3/3 without approval"; 0)
      elif research_label != null then act("recon"; "research"; research_label; 1)
      elif has("agent-ok") | not then empty
      elif .state == "Todo" and ((.blockedBy // []) | length) > 0 then act("none"; "wait"; "blocked by \(.blockedBy | join(", "))"; 9)
      elif .state == "Todo" then act("breacher"; "build"; "human approval"; 4)
      elif .state == "In Review" and .pr != null then
        if .pr.ci == "red" then fix("ci"; "CI red")
        elif (.pr.ci | IN("green", "unavailable") | not) then empty
        elif $s == null or (.pr.headAt > $s.at) then review(if .pr.ci == "green" then "CI green, no verdict on head" else "CI unavailable, no verdict on head" end)
        elif $s.verdict == "CHANGES" then fix("changes"; "Sentinel round \($s.round)/3: changes")
        else empty end
      else empty end
    end;
  if type != "object" or (.missions | type) != "array" then error("bad snapshot") else . end
  | if all(.missions[]; valid) then . else error("bad mission") end
  | ($excl | split(",")) as $ex | ($only | split(",")) as $on
  | [.missions[] | select(.project as $p | $off | index([$p]) | not) | route
     | "\(.mission):\(.action)" as $key | .action as $act
     | select(($ex | index([$key])) == null)
     | select($act == "wait" or ($on | length) == 0 or ($on | index([$act])) != null)]
  | sort_by(.sort)
  | reduce .[] as $a ({actions: [], deferred: [], blocked: [], b: 0};
      ($a.group // [$a] | map(del(.sort, .group))) as $g
      | if $a.action == "wait" then .blocked += [$a.mission]
      elif (.actions | length) + ($g | length) > $maxall or ($a.agent == "breacher" and .b >= $maxb)
      then .deferred += [$a.mission]
      else .actions += $g | .b += (if $a.agent == "breacher" then 1 else 0 end) end)
  | del(.b)' 2>/dev/null || { echo "route.sh: input must be a board snapshot {missions:[...]}" >&2; exit 2; }
