#!/usr/bin/env bash
# Tests for skills/dispatch/scripts/queue-github.sh (phase 6, D12): the work queue read from GitHub Issues, printed as
# the JSON the dispatch scripts already read from Linear. gh is a stub that serves fixtures and refuses anything it was
# not told to serve, so a stray call fails the test. The contract tests pipe the adapter's output into the REAL
# consumers (route.sh, budget.sh, auto-approve.sh) and compare it with the same facts in the Linear shape. Usage: bash tests/queue-github.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
qg="$here/skills/dispatch/scripts/queue-github.sh"
rt="$here/skills/dispatch/scripts/route.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }

root="$tmp/root"; fix="$tmp/fix"; mkdir -p "$root/ops" "$fix" "$tmp/bin"
# The registry: project -> repo (Overwatch reads the same file).
printf 'Factory\tsaltylvn/the-factory\t.\t-\tready\t-\nframe\tsaltylvn/frame\tprojects/frame\t-\tready\t-\n' > "$root/ops/projects.tsv"
export FACTORY_ROOT="$root" FIX="$fix"

# gh stub: GET only, fixed repo, fixtures by path. Anything else exits 1 and is logged.
cat > "$tmp/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$FIX/calls.log"
[ -z "${STUB_GH_FAIL:-}" ] || { echo "gh: HTTP 502" >&2; exit 1; }
if [ -n "${STUB_GH_FAIL_ON:-}" ]; then case "$*" in $STUB_GH_FAIL_ON) echo "gh: HTTP 502" >&2; exit 1 ;; esac; fi   # fail only the calls matching this glob
case "${1:-}" in
  api)
    shift; p=""; jqf=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --jq) jqf="$2"; shift 2 ;;
        --hostname) [ "${2:-}" = github.com ] || exit 1; shift 2 ;;
        --paginate) shift ;;
        -X|--method|-f|-F|--field|--raw-field|--input) echo "gh stub: write refused: $*" >&2; exit 1 ;;
        *) p="$1"; shift ;;
      esac
    done
    case "$p" in
      repos/saltylvn/the-factory/issues\?*)
        l="${p#*labels=}"; l="${l%%&*}"; [ "${p#*state=open}" != "$p" ] || exit 1
        f="$FIX/list-${l//:/_}.json"; [ -f "$f" ] && cat "$f" || echo '[]' ;;
      repos/saltylvn/the-factory/issues/*/dependencies/blocked_by)
        n="${p#repos/saltylvn/the-factory/issues/}"; n="${n%%/*}"
        f="$FIX/blocked-$n.json"; [ -f "$f" ] && cat "$f" || echo '[]' ;;
      repos/saltylvn/the-factory/issues/*/comments\?*)
        n="${p#repos/saltylvn/the-factory/issues/}"; n="${n%%/*}"
        f="$FIX/comments-$n.json"; [ -f "$f" ] && cat "$f" || echo '[]' ;;
      repos/saltylvn/the-factory/actions/jobs/[0-9]*)   # a job (the drill: steps empty = the job never started)
        n="${p#repos/saltylvn/the-factory/actions/jobs/}"
        f="$FIX/job-$n.json"; [ -f "$f" ] || { echo "gh: HTTP 404" >&2; exit 1; }
        if [ -n "$jqf" ]; then jq -r "$jqf" "$f"; else cat "$f"; fi ;;
      repos/saltylvn/the-factory/issues/[0-9]*)   # one issue (show); a missing fixture is a 404
        n="${p#repos/saltylvn/the-factory/issues/}"
        f="$FIX/issue-$n.json"; [ -f "$f" ] && cat "$f" || { echo "gh: HTTP 404" >&2; exit 1; } ;;
      *) echo "gh stub: unexpected api $p" >&2; exit 1 ;;
    esac ;;
  pr)
    shift; [ "${1:-}" = list ] || exit 1; shift
    repo=""; search=""
    while [ $# -gt 0 ]; do case "$1" in --repo) repo="$2"; shift 2 ;; --search) search="$2"; shift 2 ;; --state|--limit|--json) shift 2 ;; *) exit 1 ;; esac; done
    n="${search#GH-}"; n="${n%% *}"
    [ "$repo" = saltylvn/the-factory ] || { echo '[]'; exit 0; }
    f="$FIX/pr-$n.json"; [ -f "$f" ] && cat "$f" || echo '[]' ;;
  *) echo "gh stub: unexpected: $*" >&2; exit 1 ;;
esac
EOF
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH"

# iss <n> <state-label|-> <labels csv> [due_on] [body] [state_reason]  -> one issue object as the REST API returns it
iss() { jq -cn --argjson n "$1" --arg s "$2" --arg l "$3" --arg due "${4:-}" --arg body "${5-text}" --arg sr "${6:-}" '
  {number: $n, title: "ignored", body: $body, state: (if $sr == "" then "open" else "closed" end),
   state_reason: (if $sr == "" then null else $sr end),
   labels: ((if $s == "-" then [] else [$s] end) + ($l | split(",") | map(select(. != ""))) | map({name: .})),
   milestone: (if $due == "" then null else {due_on: $due} end)}'; }
list() { jq -cs '.' > "$fix/list-$1.json"; }   # list state_todo < issues
pr() { # ticket-number ci headAt [review body at]... -> the array gh pr list --json prints (the body cites GH-<n>)
  local n="$1" ci="$2" head="$3"; shift 3; local rv='[]'
  while [ $# -gt 0 ]; do rv="$(jq -c --arg b "$1" --arg a "$2" '. + [{body:$b, submittedAt:$a}]' <<<"$rv")"; shift 2; done
  jq -cn --arg n "$n" --arg ci "$ci" --arg h "$head" --argjson r "$rv" '[{number: 41, body: ("Closes GH-" + $n), headRefOid: "0123456789abcdef0123456789abcdef01234567",
    commits: [{committedDate: "2026-12-01T00:00:00Z"}, {committedDate: $h}], reviews: $r,
    statusCheckRollup: (if $ci == "none" then [] elif $ci == "green" then [{conclusion: "SUCCESS"}, {conclusion: "NEUTRAL"}]
      elif $ci == "red" then [{conclusion: "SUCCESS"}, {conclusion: "FAILURE"}] else [{conclusion: "SUCCESS"}, {state: "PENDING"}] end)}]'; }
fresh() { rm -rf "$fix"; mkdir -p "$fix"; : > "$fix/calls.log"; }
snap() { bash "$qg" snapshot 2>"$tmp/err"; }
code() { set +e; "$@" >"$tmp/out" 2>"$tmp/err"; local c=$?; set -e; echo "$c"; }
T1=2026-12-06T10:00:00Z; T2=2026-12-06T12:00:00Z

# The board used by most tests: three Todo, one In Review (green), one In Review (red), plus rows that must be skipped.
board() {
  fresh
  { iss 1 state:todo agent-ok,project:Factory,priority:urgent,Feature 2026-12-14T08:00:00Z
    iss 2 state:todo agent-ok,project:Factory
    iss 3 state:todo agent-ok,project:Factory,priority:low
    iss 6 state:todo agent-ok,project:Factory,state:in-review   # two state labels: ambiguous, skipped
    iss 7 state:todo agent-ok                                   # no project label: skipped
    iss 11 state:todo agent-ok,project:Nowhere                  # project not in the registry: skipped
    jq -cn '{number: 12, title: "a pull request", state: "open", labels: [{name: "state:todo"}, {name: "project:Factory"}], pull_request: {}}'; } | list state_todo
  { iss 4 state:in-review agent-ok,project:Factory; iss 5 state:in-review agent-ok,project:Factory; } | list state_in-review
  iss 8 - '' '' text completed | jq -cs '.' > "$fix/blocked-3.json"                  # a closed blocker no longer blocks
  { iss 9 state:todo ''; iss 8 - '' '' text completed; } | jq -cs '.' > "$fix/blocked-2.json"   # one open, one done
  pr 4 green $T1 > "$fix/pr-4.json"; pr 5 red $T1 > "$fix/pr-5.json"
}

# ---- snapshot: the board route.sh reads ----
test_snapshot_ids_and_states() { board; snap | jq -r '.missions[] | "\(.id) \(.state)"' > "$tmp/o"
  t [ "$(cat "$tmp/o")" = "$(printf 'GH-1 Todo\nGH-2 Todo\nGH-3 Todo\nGH-4 In Review\nGH-5 In Review')" ]; }
test_snapshot_skips_ambiguous_and_unregistered_with_a_note() { board; snap >/dev/null
  t grep -q 'GH-6' "$tmp/err"; t grep -q 'GH-7' "$tmp/err"; t grep -q 'GH-11' "$tmp/err"
  t [ "$(snap | jq '[.missions[].id] | index("GH-12")')" = null ]; }       # a pull request is not a ticket
test_snapshot_labels_exclude_the_prefixed_ones() { board
  t [ "$(snap | jq -c '.missions[0].labels')" = '["agent-ok","Feature"]' ]; }
test_snapshot_project_priority_due() { board
  t [ "$(snap | jq -c '.missions[0] | [.project, .priority, .dueDate]')" = '["Factory",{"value":1,"name":"Urgent"},"2026-12-14"]' ]
  t [ "$(snap | jq -c '.missions[2] | [.priority.name, .dueDate]')" = '["Low",null]' ]
  t [ "$(snap | jq -c '.missions[1] | has("priority")')" = false ]; }
test_snapshot_blocked_by_lists_only_open_blockers() { board
  t [ "$(snap | jq -c '[.missions[] | select(.state == "Todo") | .blockedBy]')" = '[[],["GH-9"],[]]' ]; }
test_snapshot_pr_for_in_review() { board
  t [ "$(snap | jq -c '.missions[3].pr | [.number, .headSha, .ci, .headAt, (.reviews | length)]')" = '[41,"0123456789abcdef0123456789abcdef01234567","green","2026-12-06T10:00:00Z",0]' ]
  t [ "$(snap | jq -r '.missions[4].pr.ci')" = red ]
  t [ "$(snap | jq -c '.missions[0].pr')" = null ]; }
test_snapshot_ci_pending_and_none() { board
  pr 4 pending $T1 > "$fix/pr-4.json"; pr 5 none $T1 > "$fix/pr-5.json"
  t [ "$(snap | jq -c '[.missions[3].pr.ci, .missions[4].pr.ci]')" = '["pending","none"]' ]; }
test_snapshot_reviews_keep_body_and_time() { board
  pr 4 green $T1 '[Sentinel] Round 1/3 · CHANGES' $T2 > "$fix/pr-4.json"
  t [ "$(snap | jq -c '.missions[3].pr.reviews')" = '[{"body":"[Sentinel] Round 1/3 · CHANGES","at":"2026-12-06T12:00:00Z"}]' ]; }
test_snapshot_in_review_without_a_pr_is_null() { board; rm "$fix/pr-4.json"
  t [ "$(snap | jq -c '.missions[3].pr')" = null ]; }
test_snapshot_pr_body_must_cite_the_ticket() { board
  pr 41 green $T1 > "$fix/pr-4.json"      # the search for GH-4 returned the PR of GH-41: not ours
  t [ "$(snap | jq -c '.missions[3].pr')" = null ]; }
test_snapshot_empty_queue() { fresh; t [ "$(snap | jq -c .)" = '{"missions":[]}' ]; }
test_snapshot_reads_only_the_three_working_states() { board; snap >/dev/null
  t [ "$(grep -c 'labels=state:todo' "$fix/calls.log")" -ge 1 ]; t [ "$(grep -c 'labels=state:in-progress' "$fix/calls.log")" -ge 1 ]
  t [ "$(grep -c 'labels=state:backlog' "$fix/calls.log")" -eq 0 ]; t [ "$(grep -c 'labels=state:needs-commander' "$fix/calls.log")" -eq 0 ]; }
test_snapshot_makes_no_writes() { board; snap >/dev/null
  t [ "$(grep -cE -- '-X|--method|-f |-F |--field|--input' "$fix/calls.log")" -eq 0 ]; }

# ---- the contract: the real consumers accept the adapter's output, and decide as they do for the Linear shape ----
route() { bash "$rt"; }
test_contract_route_accepts_the_snapshot() { board; local c; c="$(code bash -c "bash '$qg' snapshot | bash '$rt'")"; t [ "$c" -eq 0 ]
  t [ "$(jq -r '[.actions[].mission] | unique | join(",")' "$tmp/out")" != "" ]; }
test_contract_same_facts_same_decisions() { board
  local gh lin
  gh="$(bash "$qg" snapshot 2>/dev/null | route | sed 's/GH-/OPS-/g')"
  lin="$(jq -cn '{missions: [
      {id:"OPS-1", state:"Todo", labels:["agent-ok","Feature"], comments:[], blockedBy:[], project:"Factory", priority:{value:1,name:"Urgent"}, dueDate:"2026-12-14", pr:null},
      {id:"OPS-2", state:"Todo", labels:["agent-ok"], comments:[], blockedBy:["OPS-9"], project:"Factory", pr:null},
      {id:"OPS-3", state:"Todo", labels:["agent-ok"], comments:[], blockedBy:[], project:"Factory", priority:{value:4,name:"Low"}, pr:null},
      {id:"OPS-4", state:"In Review", labels:["agent-ok"], comments:[], project:"Factory",
        pr:{number:41, headSha:"0123456789abcdef0123456789abcdef01234567", ci:"green", headAt:"2026-12-06T10:00:00Z", reviews:[]}},
      {id:"OPS-5", state:"In Review", labels:["agent-ok"], comments:[], project:"Factory",
        pr:{number:41, headSha:"0123456789abcdef0123456789abcdef01234567", ci:"red", headAt:"2026-12-06T10:00:00Z", reviews:[]}}]}' | route)"
  t [ "$gh" = "$lin" ]; t [ "$(jq '.actions | length' <<<"$gh")" -gt 0 ]; }
test_contract_priority_and_due_steer_the_order() { fresh
  { iss 1 state:todo agent-ok,project:Factory,priority:low; iss 2 state:todo agent-ok,project:Factory,priority:urgent
    iss 3 state:todo agent-ok,project:Factory 2026-12-10T00:00:00Z; } | list state_todo
  t [ "$(bash "$qg" snapshot 2>/dev/null | ROUTE_MAX_BREACHER=1 ROUTE_MAX_ACTIONS=1 route | jq -r '.actions[0].mission')" = GH-3 ]; }   # the nearest due date wins

test_contract_auto_approve_accepts_the_tickets() { fresh   # the real input check: a bad shape is exit 2; no settings doc reads as guarded, exit 0
  iss 20 state:backlog agent-ok,project:Factory '' $'Goal\n\n## Acceptance criteria\n- x' | list state_backlog
  iss 9 state:in-progress '' | jq -cs '.' > "$fix/blocked-20.json"
  local c; c="$(code bash -c "bash '$qg' tickets backlog | bash '$here/skills/dispatch/scripts/auto-approve.sh'")"
  t [ "$c" -eq 0 ]; t [ "$(jq -r .mode "$tmp/out")" = guarded ]; }

# ---- tickets: Backlog (auto-approve.sh) and Needs Commander (merge gate) ----
test_tickets_backlog_shape() { fresh
  { iss 20 state:backlog agent-ok,project:Factory '' $'Goal\n\n## Acceptance criteria\n- x'; iss 21 state:backlog project:frame '' ''; } | list state_backlog
  { iss 9 state:in-progress ''; iss 8 - '' '' text completed; iss 7 - '' '' text not_planned; } | jq -cs '.' > "$fix/blocked-20.json"
  bash "$qg" tickets backlog 2>/dev/null > "$tmp/o"
  t [ "$(jq -c '.tickets[0] | [.id, .state, .labels, .project]' "$tmp/o")" = '["GH-20","Backlog",["agent-ok"],"Factory"]' ]
  t [ "$(jq -c '.tickets[0].blockers' "$tmp/o")" = '[{"id":"GH-9","state":"In Progress"},{"id":"GH-8","state":"Done"},{"id":"GH-7","state":"Canceled"}]' ]
  t [ "$(jq -r '.tickets[0].description' "$tmp/o")" = "$(printf 'Goal\n\n## Acceptance criteria\n- x')" ]
  t [ "$(jq -c '.tickets[1] | [.id, .project, .blockers, .description]' "$tmp/o")" = '["GH-21","frame",[],""]' ]
  t [ "$(jq -r '.tickets[0].title' "$tmp/o")" = ignored ]; }   # GH-232: Planner's brief lists open tickets by title
test_tickets_null_body_is_null() { fresh; jq -cn '{number: 22, body: null, state: "open", state_reason: null, labels: [{name:"state:backlog"},{name:"project:Factory"}], milestone: null}' | list state_backlog
  t [ "$(bash "$qg" tickets backlog 2>/dev/null | jq -c '.tickets[0].description')" = null ]; }
test_tickets_needs_commander() { fresh; iss 30 state:needs-commander agent-ok,project:Factory | list state_needs-commander
  t [ "$(bash "$qg" tickets needs-commander 2>/dev/null | jq -c '.tickets[0] | [.id, .state, .labels]')" = '["GH-30","Needs Commander",["agent-ok"]]' ]; }
test_tickets_unknown_state_is_usage_error() { fresh; t [ "$(code bash "$qg" tickets 'done')" -eq 2 ]; t [ "$(code bash "$qg" tickets)" -eq 2 ]; }

# ---- trail: the log issue's comments for budget.sh ----
test_trail_oldest_first_with_both_pages() { fresh
  # gh api --paginate prints each page as its own JSON array, one after the other: two pages here
  { jq -cn '[{body:"[Overwatch] Dispatch run A", created_at:"2026-12-10T17:00:00Z", user:{id:1}}]'
    jq -cn '[{body:"[Overwatch] Dispatch run B", created_at:"2026-12-10T18:00:00Z", user:{id:1}}]'; } > "$fix/comments-93.json"
  t [ "$(bash "$qg" trail GH-93 2>/dev/null | jq -c .)" = '[{"body":"[Overwatch] Dispatch run A","createdAt":"2026-12-10T17:00:00Z"},{"body":"[Overwatch] Dispatch run B","createdAt":"2026-12-10T18:00:00Z"}]' ]; }
test_trail_feeds_budget_check() { fresh
  jq -cn '[{body:"[Overwatch] Dispatch run 2026-12-10T09:00:00-0800\tactions=1\tdeferred=0\tGH-1:breacher:build:ok", created_at:"2026-12-10T17:00:00Z"}]' > "$fix/comments-93.json"
  local c; c="$(code bash -c "bash '$qg' trail GH-93 | DISPATCH_NOW=2026-12-10T10:00:00-0800 DISPATCH_LOG='$tmp/none.log' bash '$here/skills/dispatch/scripts/budget.sh' check")"
  t [ "$c" -eq 0 ]; t grep -q 'breacher_left=5' "$tmp/out"; }
test_trail_bad_id() { fresh; t [ "$(code bash "$qg" trail 93)" -eq 2 ]; t [ "$(code bash "$qg" trail 'GH-1; rm')" -eq 2 ]; t [ "$(code bash "$qg" trail)" -eq 2 ]; }

# ---- show: one ticket for an agent (read-only) ----
# one <n> <state-label|-> <labels csv> [body] [state_reason] -> $fix/issue-<n>.json, the issue as GET issues/<n> returns it
one() { iss "$1" "$2" "$3" "" "${4-text}" "${5:-}" | jq -c --arg t "${6-A title}" '. + {title: $t}' > "$fix/issue-$1.json"; }
show() { bash "$qg" show "$1" 2>"$tmp/err"; }
test_show_shape() { fresh; one 40 state:todo agent-ok,project:Factory,priority:high,Feature $'Goal\n\n## Acceptance criteria\n- x' '' 'Fix the thing'
  { iss 9 state:in-progress ''; iss 8 - '' '' text completed; iss 7 - '' '' text not_planned; iss 6 state:todo ''; } | jq -cs '.' > "$fix/blocked-40.json"
  show GH-40 > "$tmp/o"
  t [ "$(jq -c 'keys' "$tmp/o")" = '["blockers","description","id","labels","project","state","title"]' ]
  t [ "$(jq -c '[.id, .title, .state, .labels, .project]' "$tmp/o")" = '["GH-40","Fix the thing","Todo",["agent-ok","Feature"],"Factory"]' ]
  t [ "$(jq -r .description "$tmp/o")" = "$(printf 'Goal\n\n## Acceptance criteria\n- x')" ]
  t [ "$(jq -c .blockers "$tmp/o")" = '[{"id":"GH-9","state":"In Progress"},{"id":"GH-8","state":"Done"},{"id":"GH-7","state":"Canceled"},{"id":"GH-6","state":"Todo"}]' ]; }
test_show_every_open_state() { fresh; local s
  for s in backlog:Backlog todo:Todo in-progress:"In Progress" in-review:"In Review" needs-commander:"Needs Commander"; do
    one 41 "state:${s%%:*}" project:Factory; t [ "$(show GH-41 | jq -r .state)" = "${s#*:}" ]; done; }
test_show_closed_issue_is_done_or_canceled() { fresh
  one 42 - project:Factory text completed; t [ "$(show GH-42 | jq -r .state)" = Done ]
  one 43 - project:Factory text not_planned; t [ "$(show GH-43 | jq -r .state)" = Canceled ]
  one 44 state:todo project:Factory text completed; t [ "$(show GH-44 | jq -r .state)" = Done ]; }   # a leftover state: label never reopens it
test_show_no_blockers_and_null_body() { fresh; jq -cn '{number: 45, title: "T", body: null, state: "open", state_reason: null, labels: [{name:"state:backlog"},{name:"project:frame"}], milestone: null}' > "$fix/issue-45.json"
  show GH-45 > "$tmp/o"; t [ "$(jq -c '[.description, .blockers, .project]' "$tmp/o")" = '[null,[],"frame"]' ]; }
test_show_pull_request_is_refused() { fresh; jq -cn '{number: 46, title: "T", body: "x", state: "open", labels: [{name: "state:todo"}, {name: "project:Factory"}], pull_request: {}}' > "$fix/issue-46.json"
  t closed bash "$qg" show GH-46; t grep -q 'GH-46' "$tmp/err"; }
test_show_breaking_the_label_rules_is_refused() { fresh
  one 47 state:todo project:Factory,state:in-review; t closed bash "$qg" show GH-47      # two states
  one 48 - project:Factory; t closed bash "$qg" show GH-48                                # open with no state
  one 49 state:todo agent-ok; t closed bash "$qg" show GH-49                              # no project
  one 50 state:todo project:Nowhere; t closed bash "$qg" show GH-50                       # project not in the registry
  one 51 state:todo project:Factory,project:frame; t closed bash "$qg" show GH-51         # two projects
  one 52 state:todo project:Factory,priority:soon; t closed bash "$qg" show GH-52         # unknown priority
  one 53 state:todo project:Factory,priority:low,priority:high; t closed bash "$qg" show GH-53   # two priorities
  one 54 state:nope project:Factory; t closed bash "$qg" show GH-54; }                    # unknown state label
test_show_unknown_issue_exit_8() { fresh; t closed bash "$qg" show GH-999; }
test_show_wrong_issue_number_exit_8() { fresh; one 55 state:todo project:Factory; cp "$fix/issue-55.json" "$fix/issue-56.json"; t closed bash "$qg" show GH-56; }   # GitHub answered for #55
test_show_gh_failures_exit_8() { fresh; one 57 state:todo project:Factory
  STUB_GH_FAIL=1 t closed bash "$qg" show GH-57
  STUB_GH_FAIL_ON='*dependencies*' t closed bash "$qg" show GH-57                          # a failing blocker lookup never reads as "no blockers"
  echo '{"message":"Not Found"}' > "$fix/blocked-57.json"; t closed bash "$qg" show GH-57
  rm "$fix/blocked-57.json"; echo '[1]' > "$fix/issue-57.json"; t closed bash "$qg" show GH-57          # a list, not an issue
  : > "$fix/issue-57.json"; t closed bash "$qg" show GH-57; }                              # nothing at all
test_show_malformed_issue_exit_8() { fresh
  jq -cn '{number: "58", title: "T", body: "x", state: "open", labels: [{name:"state:todo"},{name:"project:Factory"}]}' > "$fix/issue-58.json"; t closed bash "$qg" show GH-58
  jq -cn '{number: 59, body: "x", state: "open", labels: [{name:"state:todo"},{name:"project:Factory"}]}' > "$fix/issue-59.json"; t closed bash "$qg" show GH-59        # no title
  jq -cn '{number: 60, title: "T", body: "x", labels: [{name:"state:todo"},{name:"project:Factory"}]}' > "$fix/issue-60.json"; t closed bash "$qg" show GH-60; }     # no state
test_show_usage() { fresh; t [ "$(code bash "$qg" show)" -eq 2 ]; t [ "$(code bash "$qg" show 40)" -eq 2 ]; t [ "$(code bash "$qg" show GH-)" -eq 2 ]
  t [ "$(code bash "$qg" show 'GH-1; rm')" -eq 2 ]; t [ "$(code bash "$qg" show GH-1 GH-2)" -eq 2 ]; t [ "$(code bash "$qg" show GH-0)" -eq 2 ]; t [ "$(code bash "$qg" show GH-01)" -eq 2 ]; }
test_show_text_never_reaches_stderr() { fresh; one 61 state:todo project:Factory 'SECRET-BODY' '' 'SECRET-TITLE'; show GH-61 >/dev/null
  t [ "$(grep -c 'SECRET' "$tmp/err")" -eq 0 ]
  one 62 state:todo project:Factory,state:in-review 'SECRET-BODY' '' 'SECRET-TITLE'; bash "$qg" show GH-62 >/dev/null 2>"$tmp/err" || true; t [ "$(grep -c 'SECRET' "$tmp/err")" -eq 0 ]; }
test_show_makes_only_gets() { fresh; one 63 state:todo project:Factory; show GH-63 >/dev/null
  t [ "$(grep -c 'issues/63' "$fix/calls.log")" -ge 1 ]; t [ "$(grep -cE -- '-X|--method|-f |-F |--field|--input' "$fix/calls.log")" -eq 0 ]; }
test_show_the_ticket_it_describes_is_the_one_the_snapshot_lists() { board   # same facts through both reads
  jq -c --argjson n 1 '{number: $n, title: "T"} + (.)' <<<"$(iss 1 state:todo agent-ok,project:Factory,priority:urgent,Feature 2026-12-14T08:00:00Z)" > "$fix/issue-1.json"
  t [ "$(show GH-1 | jq -c '[.state, .labels, .project]')" = "$(snap | jq -c '.missions[0] | [.state, .labels, .project]')" ]; }

# ---- trail hides the writer's marker ----
test_trail_strips_the_writers_key_marker() { fresh
  jq -cn '[{body:"[Overwatch] Dispatch run A\tactions=0\tdeferred=0\t-\n\n<!-- factory-key: overwatch-run-0123456789abcdef -->", created_at:"2026-12-10T17:00:00Z"},
           {body:"keep <!-- factory-key: mid --> in the middle\nand text after", created_at:"2026-12-10T18:00:00Z"},
           {body:"plain", created_at:"2026-12-10T19:00:00Z"}]' > "$fix/comments-93.json"
  t [ "$(bash "$qg" trail GH-93 2>/dev/null | jq -c 'map(.body)')" = '["[Overwatch] Dispatch run A\tactions=0\tdeferred=0\t-","keep <!-- factory-key: mid --> in the middle\nand text after","plain"]' ]; }
test_trail_with_markers_feeds_budget_check() { fresh   # the dispatcher mirrors each run through the writer, which appends the marker: budget.sh must still read the trail
  jq -cn '[{body:"[Overwatch] Dispatch run 2026-12-10T09:00:00-0800\tactions=1\tdeferred=0\tGH-1:breacher:build:ok\n\n<!-- factory-key: overwatch-run-0123456789abcdef -->", created_at:"2026-12-10T17:00:00Z"}]' > "$fix/comments-93.json"
  local c; c="$(code bash -c "bash '$qg' trail GH-93 | DISPATCH_NOW=2026-12-10T10:00:00-0800 DISPATCH_LOG='$tmp/none.log' bash '$here/skills/dispatch/scripts/budget.sh' check")"
  t [ "$c" -eq 0 ]; t grep -q 'breacher_left=5' "$tmp/out"; }

# ---- failing closed ----
test_gh_failure_prints_nothing_exit_8() { board; local c; c="$(STUB_GH_FAIL=1 code bash "$qg" snapshot)"; t [ "$c" -eq 8 ]; t [ ! -s "$tmp/out" ]; }
test_malformed_api_answer_exit_8() { board; echo '{"message":"Not Found"}' > "$fix/list-state_todo.json"
  local c; c="$(code bash "$qg" snapshot)"; t [ "$c" -eq 8 ]; t [ ! -s "$tmp/out" ]; }
test_bad_issue_number_exit_8() { board; jq -cn '[{number: "1; rm", state:"open", labels:[{name:"state:todo"},{name:"project:Factory"}]}]' > "$fix/list-state_todo.json"
  local c; c="$(code bash "$qg" snapshot)"; t [ "$c" -eq 8 ]; t [ ! -s "$tmp/out" ]; }
test_unknown_op_and_extra_args() { fresh; t [ "$(code bash "$qg")" -eq 2 ]; t [ "$(code bash "$qg" frobnicate)" -eq 2 ]; t [ "$(code bash "$qg" snapshot extra)" -eq 2 ]; }
test_missing_registry_exit_8() { board; mv "$root/ops/projects.tsv" "$root/ops/projects.off"
  local c; c="$(code bash "$qg" snapshot)"; mv "$root/ops/projects.off" "$root/ops/projects.tsv"; t [ "$c" -eq 8 ]; t [ ! -s "$tmp/out" ]; }
# closed <cmd>...: the command exits 8 and prints nothing on stdout. STUB_GH_FAIL_ON=<glob> fails only the gh calls whose
# arguments match, so each call after the first list call is tested on its own (a dependency lookup that fails must
# never read as "no blockers", a PR lookup that fails never as "no PR").
closed() { local c; c="$(code "$@")"; [ "$c" -eq 8 ] && [ ! -s "$tmp/out" ]; }
test_failing_blocked_by_call_exit_8() { board
  STUB_GH_FAIL_ON='*dependencies*' t closed bash "$qg" snapshot
  fresh; iss 20 state:backlog agent-ok,project:Factory | list state_backlog
  STUB_GH_FAIL_ON='*dependencies*' t closed bash "$qg" tickets backlog; }
test_malformed_blocked_by_exit_8() { board; echo '{"message":"Not Found"}' > "$fix/blocked-1.json"
  t closed bash "$qg" snapshot
  fresh; iss 20 state:backlog agent-ok,project:Factory | list state_backlog; echo '[1]' > "$fix/blocked-20.json"
  t closed bash "$qg" tickets backlog; }
test_failing_pr_list_exit_8() { board; STUB_GH_FAIL_ON='pr list*' t closed bash "$qg" snapshot; }
test_malformed_pr_list_exit_8() { board; echo 'not json' > "$fix/pr-4.json"; t closed bash "$qg" snapshot
  echo '{"x":{"body":"Closes GH-4","number":41,"headRefOid":"0123456789abcdef0123456789abcdef01234567","commits":[],"reviews":[],"statusCheckRollup":[]}}' > "$fix/pr-4.json"
  t closed bash "$qg" snapshot; }        # an object, not a list of PRs
test_failing_tickets_list_exit_8() { fresh; iss 20 state:backlog agent-ok,project:Factory | list state_backlog
  STUB_GH_FAIL_ON='*labels=state:backlog*' t closed bash "$qg" tickets backlog
  STUB_GH_FAIL_ON='*labels=state:needs-commander*' t closed bash "$qg" tickets needs-commander; }
test_trail_failures_exit_8() { fresh; STUB_GH_FAIL_ON='*comments*' t closed bash "$qg" trail GH-93
  jq -cn '[{created_at:"2026-12-10T17:00:00Z"}]' > "$fix/comments-93.json"; t closed bash "$qg" trail GH-93      # no body
  jq -cn '[{body:"x"}]' > "$fix/comments-93.json"; t closed bash "$qg" trail GH-93; }                            # no created_at
test_empty_answer_is_a_failure_exit_8() { board; : > "$fix/list-state_todo.json"; t closed bash "$qg" snapshot   # gh printed nothing, not even []
  : > "$fix/comments-93.json"; t closed bash "$qg" trail GH-93; }
# Issue #213 (the drill): a check that failed without running a step (billing block) is "unavailable", never "red".
ci_jobs() { # job-id... : PR 5 gets one failed check per id (url .../job/<id>); then pass job-<id>.json fixtures to the test
  local ids=() i; for i in "$@"; do ids+=("{\"conclusion\":\"FAILURE\",\"detailsUrl\":\"https://github.com/saltylvn/the-factory/actions/runs/9/job/$i\"}"); done
  local rollup; rollup="[{\"conclusion\":\"SUCCESS\"},$(IFS=,; echo "${ids[*]}")]"
  jq -c --argjson r "$rollup" '.[0].statusCheckRollup = $r' "$fix/pr-5.json" > "$fix/pr-5.tmp" && mv "$fix/pr-5.tmp" "$fix/pr-5.json"; }
test_snapshot_ci_unavailable_when_no_job_ran_a_step() { board; ci_jobs 501 502; echo '{"steps":[]}' > "$fix/job-501.json"; echo '{"steps":[]}' > "$fix/job-502.json"
  t [ "$(snap | jq -r '.missions[4].pr.ci')" = unavailable ]; }
test_snapshot_ci_red_when_a_failed_job_ran_steps() { board; ci_jobs 501; echo '{"steps":[{"name":"Checks"}]}' > "$fix/job-501.json"
  t [ "$(snap | jq -r '.missions[4].pr.ci')" = red ]; }
test_snapshot_ci_red_when_one_failure_is_real() { board; ci_jobs 501 502; echo '{"steps":[]}' > "$fix/job-501.json"; echo '{"steps":[{"name":"x"}]}' > "$fix/job-502.json"
  t [ "$(snap | jq -r '.missions[4].pr.ci')" = red ]; }
test_snapshot_ci_red_when_the_job_cannot_be_read() { board; ci_jobs 501   # no job fixture: the stub answers 404, so the failure stays a failure
  t [ "$(snap | jq -r '.missions[4].pr.ci')" = red ]; }
# Sentinel round 1 on PR 223: only a real empty steps array means "never ran"; an answer without one stays red (fail closed).
test_snapshot_ci_red_when_the_job_answer_has_no_steps_array() { local a
  for a in '{}' '{"steps":null}' '{"message":"Not Found"}' '{"steps":"x"}'; do board; ci_jobs 501; echo "$a" > "$fix/job-501.json"
    t [ "$(snap | jq -r '.missions[4].pr.ci')" = red ]; done; }
# A job URL that is not this repo's own Actions run never counts, even when that job id ran no step.
test_snapshot_ci_red_when_the_job_url_is_foreign() { local u
  for u in 'https://evil.example/x/job/501' 'https://github.com/other/repo/actions/runs/9/job/501' 'https://github.com/saltylvn/the-factory/actions/runs/9/job/501/x'; do
    board; ci_jobs 501; echo '{"steps":[]}' > "$fix/job-501.json"
    jq -c --arg u "$u" '.[0].statusCheckRollup[1].detailsUrl = $u' "$fix/pr-5.json" > "$fix/pr-5.tmp" && mv "$fix/pr-5.tmp" "$fix/pr-5.json"
    t [ "$(snap | jq -r '.missions[4].pr.ci')" = red ]; done; }
test_snapshot_ci_red_when_the_check_has_no_job_url() { board   # the plain fixture: FAILURE with no detailsUrl
  t [ "$(snap | jq -r '.missions[4].pr.ci')" = red ]; }

test_issue_text_never_reaches_stderr() { board
  iss 1 state:todo 'agent-ok,project:Factory' '' 'SECRET-BODY' | list state_todo; snap >/dev/null
  t [ "$(grep -c 'SECRET-BODY\|ignored' "$tmp/err")" -eq 0 ]; }

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "queue-github: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
