#!/usr/bin/env bash
# The work queue WRITTEN to GitHub Issues (phase 6, D12), as the Dispatcher GitHub App (scripts/app-token.sh dispatch,
# issues:write only). The read side is queue-github.sh; the data model is in playbook/patterns/queue-interface.md:
# a ticket is an open issue in saltylvn/the-factory with ONE state: label, ONE project: label naming a row of
# ops/projects.tsv and an optional priority: label; Done and Canceled are closed issues (completed / not planned).
# Usage:
#   queue-github-write.sh setup                          make every state:, priority: and project: label exist       -> ok
#   queue-github-write.sh move GH-<n> <state>            backlog|todo|in-progress|in-review|needs-commander|done|canceled -> ok
#   queue-github-write.sh comment GH-<n> <key> < body    post the body once per key                                  -> posted | exists
#   queue-github-write.sh create <key> < json            {title, body, labels[], milestone?}: one issue per key       -> GH-<n>
#   queue-github-write.sh block GH-<a> GH-<b>            "a is blocked by b" (issue dependency)                      -> linked | exists
# Idempotent: <key> (^[A-Za-z0-9._:-]{1,80}$) becomes a marker line "<!-- factory-key: <key> -->" at the end of the body;
# a second run with the same key finds the marker (create looks at issues in ANY state) and writes nothing.
# Input is validated BEFORE the first write (exit 2). Issue text is data: built into JSON with jq (on stdin), never
# evaluated, never an argument of any process, never echoed. The token is minted once, kept in this shell's memory, and
# handed to gh in a cleared environment (as skills/sentinel/scripts/review.sh does); every gh call, reads included, goes
# through that one helper. Nothing is printed unless every step worked.
# Run it as the dispatch scripts do, `bash <this file>` with Homebrew's bash first on PATH (the token script refuses /bin/bash).
# Agents never run it: scripts/agent-guard.sh blocks any command naming it, for every role.
# Exit: 0 ok · 2 bad usage or input, a pull request, a start-up variable set or an unknown bash · 3 kill switch on ·
#       8 token missing, gh or the API failed, or GitHub answered something unexpected (fail closed, nothing on stdout)
for v in BASH_ENV ENV SHELLOPTS BASHOPTS PS4; do
  [[ ! "$(declare -p "$v" 2>/dev/null)" =~ ^declare\ -[a-zA-Z-]*x ]] || { echo "$v is set: refusing to write the queue" >&2; exit 2; }
done
set -euo pipefail
case "$BASH" in /opt/homebrew/bin/bash|/usr/local/bin/bash|/usr/bin/bash|/bin/bash) ;;
  *) echo "queue-github-write: the shell reports itself as '$BASH', not a known bash: refusing" >&2; exit 2 ;; esac
# This script's own names are never exported, whatever the caller exported: the token stays in this shell's memory.
declare +x v src dir root token op id n a b target key in body reg projects gdir REPO states gpath f e m p j _ 2>/dev/null || true

REPO=saltylvn/the-factory     # fixed: the queue lives in one repo, on github.com
die() { echo "queue-github-write: $1" >&2; exit 8; }
bad() { echo "queue-github-write: $1" >&2; exit 2; }
usage() { echo "usage: queue-github-write.sh setup | move GH-<n> <state> | comment GH-<n> <key> < body | create <key> < json | block GH-<a> GH-<b>" >&2; exit 2; }

ID_RE='^GH-[1-9][0-9]*$'; KEY_RE='^[A-Za-z0-9._:-]{1,80}$'
op="${1:-}"; [ -n "$op" ] || usage
case "$op" in
  setup)   [ $# -eq 1 ] || usage ;;
  move)    [ $# -eq 3 ] && [[ "$2" =~ $ID_RE ]] || usage
           case "$3" in backlog|todo|in-progress|in-review|needs-commander|done|canceled) ;; *) usage ;; esac ;;   # one word, not a phrase made of them
  comment) [ $# -eq 3 ] && [[ "$2" =~ $ID_RE && "$3" =~ $KEY_RE ]] || usage ;;
  create)  [ $# -eq 2 ] && [[ "$2" =~ $KEY_RE ]] || usage ;;
  block)   [ $# -eq 3 ] && [[ "$2" =~ $ID_RE && "$3" =~ $ID_RE ]] || usage
           [ "$2" != "$3" ] || bad "an issue cannot block itself" ;;
  *) usage ;;
esac

# This checkout, from the script's own place (never the environment).
src="${BASH_SOURCE[0]}"; dir="${src%/*}"; [[ "$dir" != "$src" ]] || dir=.
root="$(cd -P -- "$dir/../../.." && pwd -P)"

# The registry's project names (column 1 of every non-comment row), as a JSON array.
read_projects() {
  local reg="$root/ops/projects.tsv" p
  [ -f "$reg" ] || bad "project registry not found"
  p="$(awk -F'\t' '!/^#/ && NF >= 2 { print $1 }' "$reg" | jq -Rnc '[inputs]')" || bad "project registry unreadable"
  jq -e 'length > 0' <<<"$p" >/dev/null 2>&1 || bad "project registry has no projects"
  printf '%s\n' "$p"
}

# ---- validate all input before any token is minted or any write is made
case "$op" in
  comment)
    IFS= read -r -d '' body || true                                   # all of stdin, with a builtin
    while [[ "$body" == *$'\n' ]]; do body="${body%$'\n'}"; done
    [[ "$body" == *[![:space:]]* ]] || bad "the comment body is empty"
    [ "${#body}" -le 60000 ] || bad "the comment body is longer than 60000 characters"
    ;;
  create)
    IFS= read -r -d '' in || true
    projects="$(read_projects)" || exit 2
    # \A and \z, not ^ and $: in jq's regex ^ and $ also match at a line break. Labels are listed by name: exactly one
    # of the five open states, exactly one registered project, at most one of the four priorities.
    jq -e --argjson reg "$projects" '
      def label_ok: type == "string" and test("\\A[A-Za-z0-9][A-Za-z0-9 ._:/-]{0,49}\\z");
      def line_ok($max): type == "string" and length >= 1 and length <= $max and test("[^ \\t]") and (test("[\\n\\r]") | not);
      type == "object"
      and (.title | line_ok(256))
      and (.body | type == "string" and length <= 60000)
      and (.labels | type == "array" and all(.[]; label_ok) and (unique | length) == length)
      and ([.labels[] | select(startswith("state:"))] | length == 1 and all(.[]; . as $s | ["state:backlog","state:todo","state:in-progress","state:in-review","state:needs-commander"] | index($s) != null))
      and ([.labels[] | select(startswith("project:")) | .[8:]] | length == 1 and all(.[]; . as $p | $reg | index($p) != null))
      and ([.labels[] | select(startswith("priority:"))] | length <= 1 and all(.[]; . as $s | ["priority:urgent","priority:high","priority:medium","priority:low"] | index($s) != null))
      and ((has("milestone") | not) or (.milestone | line_ok(100)))' <<<"$in" >/dev/null 2>&1 \
      || bad "create: input must be {title (one line, 1-256), body (string, <= 60000), labels (one open state:, one registered project:, at most one priority:), milestone? (one line, <= 100)}"
    ;;
esac

# ---- kill switch (exit 3, no token, no gh call), then ONE token
FACTORY_ROOT="$root" "$BASH" "$root/skills/kill-switch/scripts/kill-switch.sh" check || exit 3
token="$("$BASH" "$root/scripts/app-token.sh" dispatch "$REPO")" || token=""
[[ -n "$token" ]] || { echo "Dispatcher token missing: refusing to write the queue" >&2; exit 8; }

# gh's config folder and home: a fixed, root-owned, empty folder that nothing running as this user can write.
gdir=/var/empty
[[ ! -w "$gdir" && ! -w /var ]] || die "$gdir is writable by this user: refusing"

# The only place gh runs: <method> <path> [json body], and "list" as a method for a paginated GET. The body goes in on
# stdin (--input -); the environment is cleared of every variable and function, then holds five names (PATH is fixed
# unless FACTORY_TESTING=1, which tests need for their stub). Prints gh's answer; its exit code is the result.
ghx() {
  local m="$1" p="$2" j="${3-}"
  declare +x m p j      # a caller that exported these names would make the locals exported, and the clearing below would unset them
  if [ -n "$j" ]; then printf '%s' "$j"; else :; fi | (
    gpath=/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin; [[ "${FACTORY_TESTING:-}" != 1 ]] || gpath="$PATH"
    for f in $(compgen -A function); do unset -f "$f"; done
    for e in $(compgen -e); do unset "$e" 2>/dev/null || true; done
    [ -z "$(compgen -e)" ] || { echo "queue-github-write: could not clear the environment" >&2; exit 2; }
    export PATH="$gpath" HOME="$gdir" GH_CONFIG_DIR="$gdir" GH_PROMPT_DISABLED=1 GH_TOKEN="$token"
    if [ "$m" = list ]; then exec gh api --hostname github.com --paginate "$p" </dev/null; fi
    if [ "$m" = GET ]; then exec gh api --hostname github.com "$p" </dev/null; fi
    exec gh api --hostname github.com --method "$m" "$p" --input -
  )
}
# GET one object / a list (pages joined into one array; an empty answer is a failure) / a write whose answer is checked.
get_obj() {
  local o; o="$(ghx GET "$1")" || die "gh api failed: GET ${1%%\?*}"
  [ -n "$o" ] || die "empty answer from GitHub: ${1%%\?*}"
  jq -e 'type == "object"' <<<"$o" >/dev/null 2>&1 || die "unexpected answer from GitHub: ${1%%\?*}"
  printf '%s\n' "$o"
}
get_list() {
  local o; o="$(ghx list "$1")" || die "gh api failed: GET ${1%%\?*}"
  [ -n "$o" ] || die "empty answer from GitHub: ${1%%\?*}"
  jq -cs 'if all(.[]; type == "array") then add // [] else error("not a list") end' <<<"$o" 2>/dev/null \
    || die "unexpected answer from GitHub: ${1%%\?*}"
}
write() {   # <method> <path> <json>  -> the answer (a JSON object or array)
  local o; o="$(ghx "$1" "$2" "$3")" || die "gh api failed: $1 ${2%%\?*}"
  [ -n "$o" ] || die "empty answer from GitHub: ${2%%\?*}"
  jq -e 'type == "object" or type == "array"' <<<"$o" >/dev/null 2>&1 || die "unexpected answer from GitHub: ${2%%\?*}"
  printf '%s\n' "$o"
}
# The marker line a body carries so a retry finds it. Issue and comment bodies are matched as data (jq contains).
marker() { printf '<!-- factory-key: %s -->' "$1"; }
# An issue object as the REST API returns it: this number, open or closed, labels with names.
issue_ok() {   # <json> <number>
  jq -e --arg n "$2" '
    type == "object" and (.number | type == "number") and (.number | tostring) == $n and (.id | type == "number")
    and (.state == "open" or .state == "closed") and ((.labels // []) | type == "array")
    and all((.labels // [])[]; type == "object" and (.name | type == "string"))' <<<"$1" >/dev/null 2>&1
}

case "$op" in
  setup)
    projects="$(read_projects)" || exit 2
    have="$(get_list "repos/$REPO/labels?per_page=100")" || exit 8
    # label names are unique case-insensitively on GitHub, so compare that way
    want="$(jq -nc --argjson reg "$projects" '
      [("backlog","todo","in-progress","in-review","needs-commander") | {name: "state:\(.)", color: "1d76db", description: "Queue state"}]
      + [("urgent","high","medium","low") | {name: "priority:\(.)", color: "d93f0b", description: "Queue priority"}]
      + [$reg[] | {name: "project:\(.)", color: "5319e7", description: "Queue project (a row of ops/projects.tsv)"}]
      | if all(.[]; .name | test("\\A[A-Za-z0-9][A-Za-z0-9 ._:/-]{0,49}\\z")) then . else error("bad label name") end')" \
      || die "a project name in the registry cannot be a label"
    missing="$(jq -c --argjson have "$have" '[.[] | select((.name | ascii_downcase) as $w | [$have[] | (.name // "" | ascii_downcase)] | index($w) | not)]' <<<"$want")" \
      || die "unexpected label data"
    count="$(jq -r 'length' <<<"$missing")" || exit 8
    i=0
    while [ "$i" -lt "$count" ]; do
      one="$(jq -c ".[$i]" <<<"$missing")" || exit 8
      _="$(write POST "repos/$REPO/labels" "$one")" || exit 8
      i=$((i + 1))
    done
    echo ok
    ;;
  move)
    n="${2#GH-}"; target="$3"
    issue="$(get_obj "repos/$REPO/issues/$n")" || exit 8
    issue_ok "$issue" "$n" || die "unexpected issue data for GH-$n"
    ispr="$(jq -r 'has("pull_request")' <<<"$issue")" || exit 8
    [ "$ispr" = false ] || bad "GH-$n is a pull request, not a ticket"
    istate="$(jq -r .state <<<"$issue")" || exit 8
    ireason="$(jq -r '.state_reason // ""' <<<"$issue")" || exit 8
    cur="$(jq -c '[(.labels // [])[].name]' <<<"$issue")" || exit 8
    case "$target" in
      done|canceled)
        reason=completed; [ "$target" = canceled ] && reason=not_planned
        if [ "$istate" != closed ] || [ "$ireason" != "$reason" ]; then
          body="$(jq -nc --arg r "$reason" '{state: "closed", state_reason: $r}')" || exit 8
          _="$(write PATCH "repos/$REPO/issues/$n" "$body")" || exit 8
        fi
        want="$(jq -c '[.[] | select(startswith("state:") | not)]' <<<"$cur")" || exit 8
        ;;
      *)
        if [ "$istate" = closed ]; then
          _="$(write PATCH "repos/$REPO/issues/$n" '{"state":"open"}')" || exit 8
        fi
        want="$(jq -c --arg s "state:$target" '[.[] | select(startswith("state:") | not)] + [$s]' <<<"$cur")" || exit 8
        ;;
    esac
    same="$(jq -nc --argjson a "$cur" --argjson b "$want" '($a | sort) == ($b | sort)')" || exit 8
    if [ "$same" != true ]; then
      body="$(jq -nc --argjson l "$want" '{labels: $l}')" || exit 8
      _="$(write PUT "repos/$REPO/issues/$n/labels" "$body")" || exit 8
    fi
    echo ok
    ;;
  comment)
    n="${2#GH-}"; key="$3"
    mk="$(marker "$key")"
    issue="$(get_obj "repos/$REPO/issues/$n")" || exit 8       # read first: a pull request shares the number space and takes no comment
    issue_ok "$issue" "$n" || die "unexpected issue data for GH-$n"
    ispr="$(jq -r 'has("pull_request")' <<<"$issue")" || exit 8
    [ "$ispr" = false ] || bad "GH-$n is a pull request, not a ticket"
    existing="$(get_list "repos/$REPO/issues/$n/comments?per_page=100")" || exit 8
    found="$(jq -r --arg m "$mk" 'any(.[]; ((.body // "") | type == "string") and ((.body // "") | contains($m)))' <<<"$existing")" || die "unexpected comment data"
    if [ "$found" = true ]; then echo exists; exit 0; fi
    body="$(printf '%s' "$body" | jq -Rsc --arg m "$mk" '{body: (. + "\n\n" + $m)}')" || exit 8
    _="$(write POST "repos/$REPO/issues/$n/comments" "$body")" || exit 8
    echo posted
    ;;
  create)
    key="$2"; mk="$(marker "$key")"
    all="$(get_list "repos/$REPO/issues?state=all&per_page=100")" || exit 8
    hit="$(jq -r --arg m "$mk" '
      if all(.[]; type == "object" and (.number | type == "number")) then
        [.[] | select(has("pull_request") | not) | select((.body // "") | type == "string" and contains($m)) | .number] | sort | .[0] // empty
      else error("bad issue") end' <<<"$all" 2>/dev/null)" || die "unexpected issue data"
    if [ -n "$hit" ]; then echo "GH-$hit"; exit 0; fi
    # Labels first: GitHub drops a label the actor may not set, or one that does not exist, without an error. A standard
    # label (state:, priority:, project:) must already be there (setup); any other label is made here, once.
    have="$(get_list "repos/$REPO/labels?per_page=100")" || exit 8
    need="$(jq -c --argjson have "$have" '[.labels[] | select(ascii_downcase as $w | [$have[] | (.name // "" | ascii_downcase)] | index($w) | not)]' <<<"$in")" \
      || die "unexpected label data"
    std="$(jq -r '[.[] | select(startswith("state:") or startswith("priority:") or startswith("project:"))] | length' <<<"$need")" || exit 8
    [ "$std" = 0 ] || die "a state:, priority: or project: label is missing: run setup first"
    count="$(jq -r 'length' <<<"$need")" || exit 8
    i=0
    while [ "$i" -lt "$count" ]; do
      one="$(jq -c --argjson i "$i" '.[$i] | {name: ., color: "ededed", description: "Queue label"}' <<<"$need")" || exit 8
      _="$(write POST "repos/$REPO/labels" "$one")" || exit 8
      i=$((i + 1))
    done
    ms="$(jq -r '.milestone // empty' <<<"$in")" || exit 8
    mnum=""
    if [ -n "$ms" ]; then
      ml="$(get_list "repos/$REPO/milestones?state=all&per_page=100")" || exit 8
      # the title and the list reach jq on stdin (two documents), never as an argument
      mnum="$(printf '%s\n%s\n' "$in" "$ml" | jq -rs '.[0].milestone as $t | [.[1][] | select(.title == $t) | .number] | .[0] // empty' 2>/dev/null)" || die "unexpected milestone data"
      if [ -z "$mnum" ]; then
        body="$(jq -c '{title: .milestone}' <<<"$in")" || exit 8
        made="$(write POST "repos/$REPO/milestones" "$body")" || exit 8
        mnum="$(jq -er '.number | select(type == "number")' <<<"$made" 2>/dev/null)" || die "unexpected milestone answer"
      fi
    fi
    body="$(jq -c --arg m "$mk" --arg ms "$mnum" '
      {title, body: (.body + "\n\n" + $m), labels} + (if $ms == "" then {} else {milestone: ($ms | tonumber)} end)' <<<"$in")" || exit 8
    made="$(write POST "repos/$REPO/issues" "$body")" || exit 8
    num="$(jq -er '.number | select(type == "number" and . >= 1 and . == floor)' <<<"$made" 2>/dev/null)" || die "unexpected issue answer"
    want="$(jq -c '.labels' <<<"$in")" || exit 8
    jq -e --argjson want "$want" '[(.labels // [])[] | (.name // "") | ascii_downcase] as $got | all($want[]; ascii_downcase as $w | $got | index($w) != null)' \
      <<<"$made" >/dev/null 2>&1 || die "the new issue GH-$num is missing a label GitHub did not apply"
    echo "GH-$num"
    ;;
  block)
    a="${2#GH-}"; b="${3#GH-}"
    ai="$(get_obj "repos/$REPO/issues/$a")" || exit 8
    issue_ok "$ai" "$a" || die "unexpected issue data for GH-$a"
    ispr="$(jq -r 'has("pull_request")' <<<"$ai")" || exit 8
    [ "$ispr" = false ] || bad "GH-$a is a pull request, not a ticket"
    bi="$(get_obj "repos/$REPO/issues/$b")" || exit 8
    issue_ok "$bi" "$b" || die "unexpected issue data for GH-$b"
    ispr="$(jq -r 'has("pull_request")' <<<"$bi")" || exit 8
    [ "$ispr" = false ] || bad "GH-$b is a pull request, not a ticket"
    # The list can hold issues of OTHER repositories whose numbers equal $b: compare the global numeric id, not the number.
    bid="$(jq -er '.id | select(type == "number" and . >= 1 and . == floor)' <<<"$bi" 2>/dev/null)" || die "unexpected issue data for GH-$b"
    deps="$(get_list "repos/$REPO/issues/$a/dependencies/blocked_by?per_page=100")" || exit 8
    found="$(jq -r --argjson bid "$bid" 'if all(.[]; type == "object") then any(.[]; .id == $bid) else error("bad") end' <<<"$deps" 2>/dev/null)" \
      || die "unexpected dependency data"
    if [ "$found" = true ]; then echo exists; exit 0; fi
    body="$(jq -c '{issue_id: .id}' <<<"$bi")" || exit 8
    _="$(write POST "repos/$REPO/issues/$a/dependencies/blocked_by" "$body")" || exit 8
    echo linked
    ;;
esac
