#!/usr/bin/env bash
# Tests for the dispatch priority order (OPS-105) in skills/dispatch/scripts/route.sh, and the order key
# in the dispatch log (budget.sh, metrics.sh). Order: project priority, nearest due date, ticket priority,
# then the old action rank (escalate, research, review, fix, build), then oldest ticket (lowest number).
# Missing or malformed values sort last and never fail the run. Usage: bash tests/dispatch-order.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
S="$here/skills/dispatch/scripts"
root="$(mktemp -d)"; trap 'rm -rf "$root"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
route() { FACTORY_ROOT="$root" DISPATCH_LOG="$root/logs/dispatch.log" bash "$S/route.sh"; }
# m <id> <state> <projectPriority> <dueDate> <priority> [project] [pr json]; "" leaves the field out.
m() { jq -cn --arg id "$1" --arg s "$2" --arg pp "$3" --arg due "$4" --arg tp "$5" --arg p "${6:-Factory}" --argjson pr "${7:-null}" '
  {id:$id, state:$s, labels:["agent-ok"], comments:[], blockedBy:[], project:$p, pr:$pr}
  + (if $pp == "" then {} else {projectPriority:($pp | fromjson)} end)
  + (if $due == "" then {} else {dueDate:($due | fromjson)} end)
  + (if $tp == "" then {} else {priority:($tp | fromjson)} end)'; }
board() { jq -cs '{missions: .}'; }
order() { route | jq -r 'reduce .actions[].mission as $x ([]; if index([$x]) then . else . + [$x] end) | join(" ")'; }
keys() { route | jq -r '[.actions[] | "\(.mission)=\(.order)"] | unique | join(" ")'; }
GREEN='{"ci":"green","headAt":"2026-12-08T10:00:00Z","number":7,"headSha":"0123456789abcdef0123456789abcdef01234567","reviews":[]}'
RED='{"ci":"red","headAt":"2026-12-08T10:00:00Z","number":8,"headSha":"0123456789abcdef0123456789abcdef01234568","reviews":[]}'
# The registry maps each project to its repo (route.sh keys the fix ledger by <repo>#<pr>, OPS-150).
mkdir -p "$root/ops"
printf '%s\n' '# header' "$(printf 'Factory\tsaltylvn/the-factory\t.\t-\tready\t-')" "$(printf 'War Room\tsaltylvn/the-war-room\tprojects/war-room\t-\tready\t-')" > "$root/ops/projects.tsv"

# Level 2: project priority, Urgent (1) .. Low (4), then No priority (0 or missing).
test_project_priority() {
  t [ "$( { m OPS-1 Todo 0 '' ''; m OPS-2 Todo 4 '' ''; m OPS-3 Todo 1 '' ''; m OPS-4 Todo '' '' ''; m OPS-5 Todo 2 '' ''; } | board | ROUTE_MAX_ACTIONS=5 order)" = "OPS-3 OPS-5" ]
  t [ "$( { m OPS-1 Todo 0 '' ''; m OPS-2 Todo 4 '' ''; m OPS-4 Todo '' '' ''; } | board | order)" = "OPS-2 OPS-1" ]
}
# Linear returns priority as {value, name}; both shapes are read.
test_priority_object_shape() { t [ "$( { m OPS-1 Todo '{"value":3,"name":"Medium"}' '' ''; m OPS-2 Todo '{"value":1,"name":"Urgent"}' '' ''; } | board | order)" = "OPS-2 OPS-1" ]; }
# Level 3: nearest due date first; no due date after those with one.
test_due_date() { t [ "$( { m OPS-1 Todo 2 'null' 1; m OPS-2 Todo 2 '"2026-12-20"' 4; m OPS-3 Todo 2 '"2026-12-10"' 4; } | board | order)" = "OPS-3 OPS-2" ]; }
test_project_beats_due() { t [ "$( { m OPS-1 Todo 3 '"2026-12-09"' 1; m OPS-2 Todo 2 '' ''; } | board | order)" = "OPS-2 OPS-1" ]; }
# Level 4: ticket priority, Urgent .. Low, then No priority.
test_ticket_priority() { t [ "$( { m OPS-1 Todo 2 '"2026-12-10"' 0; m OPS-2 Todo 2 '"2026-12-10"' 3; m OPS-3 Todo 2 '"2026-12-10"' 1; } | board | order)" = "OPS-3 OPS-2" ]; }
test_due_beats_ticket_priority() { t [ "$( { m OPS-1 Todo 2 '' 1; m OPS-2 Todo 2 '"2026-12-30"' 4; } | board | order)" = "OPS-2 OPS-1" ]; }
# Level 5: full ties -> oldest ticket (lowest number), so the order is stable.
test_ties_oldest_first() {
  t [ "$( { m OPS-12 Todo 2 '"2026-12-10"' 2; m OPS-9 Todo 2 '"2026-12-10"' 2; m OPS-10 Todo 2 '"2026-12-10"' 2; } | board | order)" = "OPS-9 OPS-10" ]
  t [ "$( { m OPS-10 Todo 2 '"2026-12-10"' 2; m OPS-12 Todo 2 '"2026-12-10"' 2; m OPS-9 Todo 2 '"2026-12-10"' 2; } | board | order)" = "OPS-9 OPS-10" ]
}
# Missing or malformed values sort last and never fail the run.
test_bad_values_sort_last() {
  out="$( { m OPS-1 Todo '"high"' '"soon"' '9'; m OPS-2 Todo 4 '"2026-12-10"' 4; m OPS-3 Todo '2.5' '42' '{"value":"x"}'; } | board | route)"
  t [ "$(jq -r '[.actions[].mission] | join(" ")' <<<"$out")" = "OPS-2 OPS-1" ]
  t [ "$(jq -r '.deferred | join(" ")' <<<"$out")" = "OPS-3" ]
}
# Every action is ordered (build, fix, review, check, research); a review group stays whole and in order.
test_all_actions_ordered() {
  out="$( { m OPS-1 Todo '' '' ''; m OPS-2 'In Review' 1 '' '' Factory "$GREEN"; m OPS-3 'In Review' 2 '' '' Factory "$RED"; } | board | ROUTE_MAX_ACTIONS=4 route)"
  t [ "$(jq -r '[.actions[] | "\(.mission):\(.agent)"] | join(" ")' <<<"$out")" = "OPS-2:team-alpha OPS-2:team-bravo OPS-2:sentinel OPS-3:breacher" ]
  t [ "$(jq -r '.deferred | join(" ")' <<<"$out")" = "OPS-1" ]
  intel="$(m OPS-4 'In Progress' 4 '' '' | jq -c '.labels += ["needs-intel"]')"
  t [ "$( { m OPS-5 Todo 1 '' ''; echo "$intel"; } | board | order)" = "OPS-5 OPS-4" ]
}
# Same priority keys: the old action rank still breaks the tie (in-flight work before new builds).
test_action_rank_within_tie() { t [ "$( { m OPS-1 Todo 2 '' ''; m OPS-2 'In Review' 2 '' '' Factory "$RED"; } | board | ROUTE_MAX_BREACHER=1 order)" = "OPS-2" ]; }
# Caps cut the lowest-priority work.
test_caps_cut_lowest() {
  out="$( { m OPS-1 Todo 4 '' ''; m OPS-2 Todo '' '' ''; m OPS-3 Todo 1 '' ''; m OPS-4 Todo 2 '' ''; } | board | route)"
  t [ "$(jq -r '[.actions[].mission] | join(" ")' <<<"$out")" = "OPS-3 OPS-4" ]
  t [ "$(jq -r '.deferred | join(" ")' <<<"$out")" = "OPS-1 OPS-2" ]
}
# An on-hold (off) repo is skipped entirely, even at Urgent with a due date.
test_off_repo_skipped() {
  mkdir -p "$root/logs"
  printf 'REPO saltylvn/the-war-room off\n' > "$root/logs/dispatch-settings"
  out="$( { m OPS-1 Todo 1 '"2026-12-09"' 1 'War Room'; m OPS-2 Todo 4 '' ''; } | board | route)"
  t [ "$(jq -c '[.actions[].mission, .deferred[], .blocked[]]' <<<"$out")" = '["OPS-2"]' ]
  rm -rf "$root/logs"
}
# The order key travels with each action (Team checks carry their review's key) for the log.
test_order_key() {
  t [ "$( { m OPS-1 Todo 2 '"2026-12-10T00:00:00Z"' 1; m OPS-2 'In Review' '' '' '' Factory "$GREEN"; } | board | ROUTE_MAX_ACTIONS=8 keys)" = "OPS-1=p2.d20261210.t1 OPS-2=p-.d-.t-" ]
}
# Same-run handoff (Step 4b) is unchanged: a green PR after a build still gets its review.
test_second_pass_review_kept() {
  t [ "$(m OPS-7 'In Review' 3 '"2026-12-10"' 2 Factory "$GREEN" | board | FACTORY_ROOT="$root" ROUTE_EXCLUDE=OPS-7:build ROUTE_ONLY=review bash "$S/route.sh" | jq -r '[.actions[].action] | join(" ")')" = "check check review" ]
}

# The log accepts the order key as an optional last field, and metrics still reads the metrics.
L="$root/dispatch.log"; NOW=2026-12-08T09:00:00-0800
b() { DISPATCH_LOG="$L" DISPATCH_NOW="$NOW" FACTORY_ROOT="$root" bash "$S/budget.sh" "$@"; }
bcode() { set +e; b "$@" >/dev/null 2>&1; c=$?; set -e; echo "$c"; }
test_log_order_key() {
  rm -f "$L"
  t [ "$(bcode log 0 OPS-1:breacher:build:ok:dur=60:tok=-:fix=0:round=-:ord=p2.d20261210.t1 OPS-2:team-alpha:check:ok:ord=p-.d-.t-)" -eq 0 ]
  t [ "$(bcode log 0 'OPS-1:breacher:build:ok:ord=p9.d-.t-')" -eq 2 ]
  t [ "$(bcode log 0 'OPS-1:breacher:build:ok:ord=p1.d2026-12-10.t1')" -eq 2 ]
  t [ "$(bcode log 0 'OPS-1:breacher:build:ok:ord=p1.d-.t1:dur=1:tok=-:fix=-:round=-')" -eq 2 ]
  out="$(DISPATCH_LOG="$L" DISPATCH_NOW="$NOW" bash "$S/metrics.sh" summary)"
  t [ "$(sed -n 2p <<<"$out")" = "$(printf 'breacher\tbuild\t1\t1\t0\t60\t60\t-\t0\t-')" ]
  t [ "$(sed -n 3p <<<"$out")" = "$(printf 'team-alpha\tcheck\t1\t1\t0\t-\t-\t-\t-\t-')" ]
}

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "dispatch-order: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
