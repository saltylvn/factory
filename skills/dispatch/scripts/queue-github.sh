#!/usr/bin/env bash
# The work queue read from GitHub Issues (phase 6, D12). Prints the JSON the dispatch scripts read (the shapes in
# playbook/patterns/queue-interface.md), so route.sh, auto-approve.sh and budget.sh never know which tracker it is.
# Usage:
#   queue-github.sh snapshot                       -> {missions:[...]} for route.sh: Todo, In Progress and In Review tickets
#   queue-github.sh tickets backlog|needs-commander -> {tickets:[...]} for auto-approve.sh (backlog) and the merge gate
#   queue-github.sh trail <GH-n>                   -> [{body, createdAt}], oldest first, a log issue's comments for budget.sh
#                                                     (the writer's trailing "<!-- factory-key: ... -->" marker line is dropped)
#   queue-github.sh show <GH-n>                    -> {id, title, state, labels, project, description, blockers:[{id, state}]}:
#                                                     one ticket, for the agent working on it. A closed issue shows Done (completed)
#                                                     or Canceled (anything else), by its state_reason, as a blocker does.
# Data model (queue-interface.md): a ticket is an open issue in saltylvn/the-factory with ONE state: label
#   (state:backlog|todo|in-progress|in-review|needs-commander) and ONE project: label naming a project in
#   ops/projects.tsv. Done and Canceled are closed issues. Its id is GH-<issue number>. Optional priority:urgent|high|
#   medium|low, the milestone's due date, and issue dependencies ("blocked by"). Other labels pass through unchanged.
#   A ticket that breaks these rules is skipped with a note on stderr (its number only, never its text) and never acted on;
#   `show` of such a ticket, or of a pull request, prints nothing and exits 8.
# Read-only: GET requests only, as the caller's gh login. Writes (moves, comments) are queue-github-write.sh's, as the Dispatcher App.
# Exit: 2 bad usage · 8 gh or the API failed, or answered something unexpected, or the registry is missing:
#   nothing is printed on stdout (fail closed). Issue text is data: parsed with jq, never evaluated, never echoed.
set -euo pipefail
root="${FACTORY_ROOT:-$HOME/Builder}"
QUEUE_REPO=saltylvn/the-factory        # fixed: the queue lives in one repo
die() { echo "queue-github: $1" >&2; exit 8; }
usage() { echo "usage: queue-github.sh snapshot | tickets backlog|needs-commander | trail GH-<n> | show GH-<n>" >&2; exit 2; }
ID_RE='^GH-[1-9][0-9]*$'

op="${1:-}"; [ -n "$op" ] || usage
case "$op" in
  snapshot) [ $# -eq 1 ] || usage ;;
  tickets)  [ $# -eq 2 ] && [[ "$2" == backlog || "$2" == needs-commander ]] || usage ;;
  trail|show) [ $# -eq 2 ] && [[ "$2" =~ $ID_RE ]] || usage ;;
  *) usage ;;
esac

# GET only. gh --paginate prints one JSON array per page; api_list joins them into one array.
api_list() {
  local o
  o="$(gh api --hostname github.com --paginate "$1")" || die "gh api failed: ${1%%\?*}"
  [ -n "$o" ] || die "empty answer from GitHub: ${1%%\?*}"   # an empty list prints [], so nothing at all is a fault
  jq -cs 'if all(.[]; type == "array") then add // [] else error("not a list") end' <<<"$o" 2>/dev/null \
    || die "unexpected answer from GitHub: ${1%%\?*}"
}

# One object (a single issue): the same failure rules, nothing at all is a fault.
api_obj() {
  local o
  o="$(gh api --hostname github.com "$1")" || die "gh api failed: ${1%%\?*}"
  [ -n "$o" ] || die "empty answer from GitHub: ${1%%\?*}"
  jq -ec 'if type == "object" then . else error("not an object") end' <<<"$o" 2>/dev/null \
    || die "unexpected answer from GitHub: ${1%%\?*}"
}

SMAP='{"state:backlog":"Backlog","state:todo":"Todo","state:in-progress":"In Progress","state:in-review":"In Review","state:needs-commander":"Needs Commander"}'
reg="$root/ops/projects.tsv"; [ -f "$reg" ] || die "project registry not found"
projects="$(awk -F'\t' '!/^#/ && NF >= 2 { print $1 "\t" $2 }' "$reg" | jq -Rnc '[inputs | split("\t") | {key: .[0], value: .[1]}] | from_entries')" \
  || die "project registry unreadable"

# Issues -> {missions, skipped}. Pull requests (the issues API lists them too) are dropped. An open issue needs exactly one
# state: label; a closed one is Done or Canceled by its state_reason, whatever labels it still carries.
NORM='
def names: [(.labels // [])[] | if type == "object" then .name else . end];
def pri: {"urgent": {"value": 1, "name": "Urgent"}, "high": {"value": 2, "name": "High"},
          "medium": {"value": 3, "name": "Medium"}, "low": {"value": 4, "name": "Low"}};
def prefixed: startswith("state:") or startswith("project:") or startswith("priority:");
if type != "array" then error("not a list") else . end
| if all(.[]; type == "object" and (.number | type) == "number" and .number >= 1 and (.number | floor) == .number
              and (.state == "open" or .state == "closed")) then . else error("bad issue") end
| map(select(has("pull_request") | not))
| map(. as $i | ($i | names) as $n
    | [$n[] | select(startswith("state:"))] as $st
    | [$n[] | select(startswith("project:")) | .[8:]] as $pj
    | [$n[] | select(startswith("priority:")) | .[9:]] as $pr
    | (if $i.state == "closed" then (if $i.state_reason == "completed" then "Done" else "Canceled" end)
       elif ($st | length) == 1 then ($smap[$st[0]] // null) else null end) as $sname
    | if $sname == null then {skip: $i.number, why: "needs exactly one known state: label"}
      elif ($pj | length) != 1 or $reg[$pj[0]] == null then {skip: $i.number, why: "needs exactly one project: label of a registered project"}
      elif ($pr | length) > 1 or (($pr | length) == 1 and pri[$pr[0]] == null) then {skip: $i.number, why: "bad priority: label"}
      else {m: ({id: "GH-\($i.number)", number: $i.number, title: $i.title, state: $sname,
                 labels: [$n[] | select(prefixed | not)], project: $pj[0],
                 dueDate: (($i.milestone // null) | if type == "object" and (.due_on | type) == "string" then .due_on[0:10] else null end),
                 description: $i.body}
                + (if ($pr | length) == 1 then {priority: pri[$pr[0]]} else {} end))} end)
| {missions: ([.[] | select(has("m")) | .m] | sort_by(.number)), skipped: [.[] | select(has("skip"))]}'

# collect <state label>... -> a JSON array of normalised tickets for those states; notes for skipped ones go to stderr
collect() {
  local want raw n all='[]'
  for want in "$@"; do
    raw="$(api_list "repos/$QUEUE_REPO/issues?state=open&labels=$want&per_page=100")" || exit 8
    n="$(jq -c --argjson smap "$SMAP" --argjson reg "$projects" "$NORM" <<<"$raw" 2>/dev/null)" || die "unexpected issue data for $want"
    jq -r '.skipped[] | "queue-github: skipped GH-\(.skip): \(.why)"' <<<"$n" >&2 || exit 8
    all="$(jq -c --argjson add "$(jq -c .missions <<<"$n")" '. + $add' <<<"$all")" || exit 8
  done
  jq -c 'sort_by(.number)' <<<"$all" || exit 8
}

# One open issue's blockers: the dependencies API lists the issues that block it.
blockers_open() {
  local o; o="$(api_list "repos/$QUEUE_REPO/issues/$1/dependencies/blocked_by")" || exit 8
  jq -c '[.[] | select(.state == "open") | "GH-\(.number)"]' <<<"$o" 2>/dev/null || die "unexpected dependency data"
}
blockers_named() {
  local o; o="$(api_list "repos/$QUEUE_REPO/issues/$1/dependencies/blocked_by")" || exit 8
  jq -c --argjson smap "$SMAP" '
    [.[] | {id: "GH-\(.number)",
            state: (if .state == "closed" then (if .state_reason == "completed" then "Done" else "Canceled" end)
                    else ([(.labels // [])[] | (if type == "object" then .name else . end) | select(startswith("state:"))]
                          | if length == 1 then ($smap[.[0]] // "Open") else "Open" end) end)}]' <<<"$o" 2>/dev/null \
    || die "unexpected dependency data"
}
# The open PR that cites GH-<n> in its body, shaped as route.sh reads it, or null.
# ci: none | pending | green | red | unavailable. A failed check whose job never ran a step (billing block, spending limit,
# runner outage: GitHub refuses the job before it starts) is not a code failure; when every failure is of that kind the PR reads
# "unavailable", so route.sh never sends Breacher to fix what no code change can fix (issue #213). A job the API cannot
# describe (no steps array, an error answer) stays a failure (red), as before. Only a job URL on this repo's own Actions
# runs counts: a check from another host or repo cannot make a failure read as "never ran".
pr_for() {
  local n="$1" repo="$2" o ids id steps never='[]'
  o="$(gh pr list --repo "$repo" --state open --search "GH-$n in:body" --limit 30 \
        --json number,headRefOid,body,commits,reviews,statusCheckRollup)" || die "gh pr list failed"
  local jre; jre="^https://github\\.com/$(sed 's/[.]/\\./g' <<<"$repo")/actions/runs/[0-9]+/job/(?<id>[0-9]+)$"
  ids="$(jq -r --arg n "$n" --arg jre "$jre" '
    [.[] | select((.body // "") | test("(^|[^A-Za-z0-9-])GH-" + $n + "([^0-9]|$)"))] | .[0] // {} | (.statusCheckRollup // [])[]
    | select((.conclusion // .state // "") | test("FAILURE|ERROR|TIMED_OUT"))
    | (.detailsUrl // "") | capture($jre)? | .id' <<<"$o" 2>/dev/null)" || die "unexpected answer from gh pr list"
  for id in $ids; do
    steps="$(gh api --hostname github.com "repos/$repo/actions/jobs/$id" --jq 'if (.steps | type) == "array" then (.steps | length) else "bad" end' 2>/dev/null)" || steps=""
    if [ "$steps" = 0 ]; then never="$(jq -c --arg i "$id" '. + [$i]' <<<"$never")"; fi
  done
  jq -c --arg n "$n" --arg jre "$jre" --argjson never "$never" '
    if type != "array" then error("not a list") else . end
    | [.[] | select((.body // "") | test("(^|[^A-Za-z0-9-])GH-" + $n + "([^0-9]|$)"))] | .[0] // null
    | if . == null then null else
        {number, headSha: .headRefOid, headAt: (.commits[-1].committedDate // null),
         reviews: [(.reviews // [])[] | {body, at: .submittedAt}],
         ci: ([(.statusCheckRollup // [])[]
               | {r: (.conclusion // .state // ""), j: ((.detailsUrl // "") | (capture($jre)? // {id: ""}) | .id)}] as $c
              | def failed: .r | test("FAILURE|ERROR|CANCELLED|TIMED_OUT");
                def never_ran: .j as $j | (.r | test("CANCELLED") | not) and any($never[]; . == $j);
                if ($c | length) == 0 then "none"
                elif any($c[]; failed and (never_ran | not)) then "red"
                elif any($c[]; failed) then "unavailable"
                elif all($c[]; .r | test("SUCCESS|NEUTRAL|SKIPPED")) then "green" else "pending" end)}
      end' <<<"$o" 2>/dev/null || die "unexpected answer from gh pr list"
}

case "$op" in
  snapshot)
    list="$(collect state:todo state:in-progress state:in-review)" || exit 8
    rows="$(jq -c '.[]' <<<"$list")" || exit 8
    out=""
    while IFS= read -r m; do
      [ -n "$m" ] || continue
      n="$(jq -r .number <<<"$m")" || exit 8
      state="$(jq -r .state <<<"$m")" || exit 8
      extra='{}'
      if [ "$state" = Todo ]; then
        b="$(blockers_open "$n")" || exit 8
        extra="$(jq -cn --argjson b "$b" '{blockedBy: $b}')" || exit 8
      fi
      if [ "$state" = "In Review" ]; then
        repo="$(jq -r --arg p "$(jq -r .project <<<"$m")" '.[$p]' <<<"$projects")" || exit 8
        p="$(pr_for "$n" "$repo")" || exit 8
        extra="$(jq -cn --argjson p "$p" '{pr: $p}')" || exit 8
      fi
      one="$(jq -c --argjson x "$extra" 'del(.number, .description, .title) + $x' <<<"$m")" || exit 8
      out+="$one"$'\n'
    done <<<"$rows"
    res="$(printf '%s' "$out" | jq -cs '{missions: .}')" || exit 8
    printf '%s\n' "$res"
    ;;
  tickets)
    list="$(collect "state:$2")" || exit 8
    rows="$(jq -c '.[]' <<<"$list")" || exit 8
    out=""
    while IFS= read -r m; do
      [ -n "$m" ] || continue
      n="$(jq -r .number <<<"$m")" || exit 8
      extra='{}'
      if [ "$2" = backlog ]; then
        b="$(blockers_named "$n")" || exit 8
        extra="$(jq -cn --argjson b "$b" '{blockers: $b}')" || exit 8
      fi
      one="$(jq -c --argjson x "$extra" '{id, title, state, labels, project, description} + $x' <<<"$m")" || exit 8
      out+="$one"$'\n'
    done <<<"$rows"
    res="$(printf '%s' "$out" | jq -cs '{tickets: .}')" || exit 8
    printf '%s\n' "$res"
    ;;
  trail)
    n="${2#GH-}"
    raw="$(api_list "repos/$QUEUE_REPO/issues/$n/comments?per_page=100")" || exit 8
    # The writer ends every comment with a "<!-- factory-key: <key> -->" marker line (its idempotency key): not part of the text.
    jq -c 'def clean: sub("(\\r?\\n)+<!-- factory-key: [A-Za-z0-9._:-]{1,80} -->\\s*\\z"; "");
           if all(.[]; type == "object" and (.body | type) == "string" and (.created_at | type) == "string")
           then map({body: (.body | clean), createdAt: .created_at}) | sort_by(.createdAt) else error("bad comment") end' <<<"$raw" 2>/dev/null \
      || die "unexpected comment data"
    ;;
  show)
    n="${2#GH-}"
    raw="$(api_obj "repos/$QUEUE_REPO/issues/$n")" || exit 8
    jq -e --argjson n "$n" '.number == $n and (.title | type) == "string"' >/dev/null 2>&1 <<<"$raw" || die "unexpected issue data for GH-$n"
    jq -e 'has("pull_request") | not' >/dev/null 2>&1 <<<"$raw" || die "GH-$n is a pull request, not a ticket"
    norm="$(jq -c --argjson smap "$SMAP" --argjson reg "$projects" "[.] | $NORM" <<<"$raw" 2>/dev/null)" || die "unexpected issue data for GH-$n"
    m="$(jq -c '.missions[0] // empty' <<<"$norm")" || exit 8
    if [ -z "$m" ]; then jq -r '.skipped[] | "queue-github: GH-\(.skip): \(.why)"' <<<"$norm" >&2 || true; exit 8; fi
    b="$(blockers_named "$n")" || exit 8
    out="$(jq -c --argjson b "$b" '{id, title, state, labels, project, description, blockers: $b}' <<<"$m")" || exit 8
    printf '%s\n' "$out"
    ;;
esac
