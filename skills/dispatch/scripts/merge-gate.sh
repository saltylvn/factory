#!/usr/bin/env bash
# Merge gate (OPS-88): in Express, a PR merges only when this script proves all 5 checks pass. No agent judges it.
# Usage:
#   merge-gate.sh <owner/repo> <pr>   stdin: {"doc": "<Factory settings doc markdown>", "ticket": {"id": "OPS-N", "labels": [...]}}
#   merge-gate.sh watch               the post-merge watch: main CI of every auto-merge not yet seen green or red
# Checks, every time, in this order (the first failure is the REASON):
#   1 ci        CI green on the head commit (gh statusCheckRollup: non-empty, all SUCCESS/NEUTRAL/SKIPPED)
#   2 sentinel  the latest "[Sentinel] Round N/3 · <verdict>" review is APPROVE and was posted on the head commit
#               (review commit.oid == headRefOid), so a newer push voids the approval
#   3 labels    ticket has agent-ok and not human; the PR has no customer-facing label
#   4 settings  settings.sh: repo is express (and MODE=express) or prototype (exempt from the mode);
#               held while logs/express-paused exists (written by watch on a red main)
#   5 risk      risk-check.sh <repo> <pr> [prototype] exits 0
# All pass -> gh pr merge --squash --match-head-commit <head> (a push after the checks makes the merge fail),
#   body "Merged-by: merge-gate"; appends "<now>\t[Overwatch] Auto-merged <repo>#<n>" to logs/dispatch.log
#   (budget.sh and metrics.sh skip that line), records it in logs/merge-gate.tsv; ticket -> Done.
# Output: "GATE=merge|hold|skip REASON=<...>", "DETAIL=<...>", then last "ACTIONS=<json>": the Linear changes for
#   dispatch to apply, [{id, state, comment}] (never Linear calls from here). A hold moves the ticket to Needs
#   Commander once per head commit and reason (logs/merge-gate.tsv); a repeat prints ACTIONS=[].
# Fail closed: anything missing or unreadable is a hold on the check that needed it (bad stdin/args: REASON=input).
# Idempotent: a merged or closed PR prints GATE=skip and changes nothing.
# Watch prints "WATCH=green|red|pending|error REPO= PR= SHA=" per auto-merge. Red: writes logs/express-paused (the
#   settings doc has no write path yet, so this is the flag), prints FLAG=express-paused and the exact REVERT=
#   command, and moves the ticket to Needs Commander. It never reverts. Pending/error are retried next run.
# Exit: 0 merge/skip/watch · 1 hold · 2 bad input · 3 kill switch.
# Env: FACTORY_ROOT (default ~/Builder), DISPATCH_LOG (default $FACTORY_ROOT/logs/dispatch.log), DISPATCH_NOW (tests).
set -euo pipefail
root="${FACTORY_ROOT:-$HOME/Builder}"; here="$(dirname "$0")"
log="${DISPATCH_LOG:-$root/logs/dispatch.log}"; dir="$(dirname "$log")"
state="$dir/merge-gate.tsv"; pause="$dir/express-paused"
now="${DISPATCH_NOW:-$(date +%Y-%m-%dT%H:%M:%S%z)}"
RE_REPO='^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'; RE_SHA='^[0-9a-f]{40}$'

done_() { printf 'ACTIONS=%s\n' "${1:-[]}"; exit "$2"; }
action() { jq -cn --arg id "$1" --arg s "$2" --arg c "$3" '[{id: $id, state: $s, comment: $c}]'; }
if [ -e "$root/.kill-switch" ] || [ -e "$root/.stand-down" ]; then
  echo "GATE=hold REASON=kill-switch"; echo "merge-gate.sh: kill switch on" >&2; done_ '[]' 3
fi
mkdir -p "$dir"; touch "$state"

# ---------- watch ----------
if [ "${1:-}" = watch ]; then
  acts='[]'
  wl() { printf 'WATCH=%s REPO=%s PR=%s SHA=%s\n' "$1" "$repo" "$pr" "$sha"; }
  # Auto-merges with no "watched" row yet: ts merged repo pr head mergesha ticket base
  while IFS=$'\t' read -r _ _ repo pr head sha ticket base; do
    [[ "$repo" =~ $RE_REPO && "$pr" =~ ^[0-9]+$ && "$ticket" =~ ^[A-Z]+-[0-9]+$ && "$base" =~ ^[A-Za-z0-9_./-]+$ ]] \
      || { echo "merge-gate.sh: skipping a malformed merge record" >&2; continue; }
    if ! [[ "$sha" =~ $RE_SHA ]]; then
      sha="$(gh pr view "$pr" --repo "$repo" --json mergeCommit 2>/dev/null | jq -r '.mergeCommit.oid // ""' 2>/dev/null || true)"
      [[ "$sha" =~ $RE_SHA ]] || { sha=-; wl error; continue; }
    fi
    runs="$(gh run list --repo "$repo" --branch "$base" --commit "$sha" --json status,conclusion 2>/dev/null)" \
      && verdict="$(jq -er 'if type != "array" then error("bad") elif length == 0 then "pending"
          elif any(.[]; .status == "completed" and (.conclusion | IN("success", "skipped", "neutral") | not)) then "red"
          elif all(.[]; .status == "completed") then "green" else "pending" end' <<<"$runs" 2>/dev/null)" \
      || { wl error; continue; }
    wl "$verdict"
    [ "$verdict" != pending ] || continue
    printf '%s\twatched\t%s\t%s\t%s\t%s\t%s\n' "$now" "$repo" "$pr" "$head" "$verdict" "$ticket" >> "$state"
    [ "$verdict" = red ] || continue
    revert="git fetch origin && git switch -c revert-pr-$pr origin/$base && git revert --no-edit $sha"
    [ -e "$pause" ] || printf '%s main CI red after the auto-merge of %s#%s (%s)\n' "$now" "$repo" "$pr" "$sha" > "$pause"
    echo "FLAG=express-paused"; echo "REVERT=$revert"
    c="$(printf '%s\n' "[Overwatch] Needs Commander: $base CI is red after the auto-merge of $repo#$pr (squash $sha)." \
      "The merge gate is paused (logs/express-paused): no more auto-merges until you delete that file. Nothing was reverted." \
      "Options:" \
      "1. Set the Factory settings mode to guarded, then revert on a branch and open a PR (recommended): $revert" \
      "2. Fix forward on a new ticket, then delete logs/express-paused once $base is green.")"
    acts="$(jq -c --argjson a "$(action "$ticket" "Needs Commander" "$c")" '. + $a' <<<"$acts")"
  done < <(awk -F'\t' '$2 == "watched" { w[$3 "#" $4] = 1 } $2 == "merged" { m[NR] = $0; k[NR] = $3 "#" $4 }
                       END { for (i = 1; i <= NR; i++) if ((i in m) && !(k[i] in w)) print m[i] }' "$state")
  done_ "$acts" 0
fi

# ---------- gate ----------
repo="${1:-}"; pr="${2:-}"
input="$(cat 2>/dev/null || true)"
if ! [[ "$repo" =~ $RE_REPO && "$pr" =~ ^[0-9]+$ ]] || ! jq -e 'type == "object" and (.doc | type) == "string"
    and (.ticket | type) == "object" and (.ticket.id | type) == "string" and (.ticket.id | test("^[A-Z]+-[0-9]+$"))
    and (.ticket.labels | type) == "array" and all(.ticket.labels[]; type == "string")' >/dev/null 2>&1 <<<"$input"; then
  echo "GATE=hold REASON=input"; echo "DETAIL=usage: merge-gate.sh <owner/repo> <pr> with {doc, ticket: {id, labels}} on stdin"
  echo "merge-gate.sh: bad arguments or stdin" >&2; done_ '[]' 2
fi
ticket="$(jq -r .ticket.id <<<"$input")"
head="-"

hold() { # hold <check> <detail>: no merge; Needs Commander once per head commit and check
  local c a='[]'
  echo "GATE=hold REASON=$1"; echo "DETAIL=$2"
  if ! awk -F'\t' -v r="$repo" -v p="$pr" -v h="$head" -v c="$1" \
      '$2 == "hold" && $3 == r && $4 == p && $5 == h && $6 == c { f = 1 } END { exit !f }' "$state"; then
    printf '%s\thold\t%s\t%s\t%s\t%s\t%s\n' "$now" "$repo" "$pr" "$head" "$1" "$ticket" >> "$state"
    c="$(printf '%s\n' "[Overwatch] Needs Commander: merge gate held $repo#$pr: $1 ($2)." "Options:" \
      "1. Fix it on the PR branch; the gate checks again on the next dispatch run (recommended)." \
      "2. Review and merge it yourself.")"
    a="$(action "$ticket" "Needs Commander" "$c")"
  fi
  done_ "$a" 1
}

pj="$(gh pr view "$pr" --repo "$repo" --json state,headRefOid,baseRefName,labels,reviews,statusCheckRollup 2>/dev/null)" \
  || hold ci "could not read the PR from GitHub"
jq -e --arg re "$RE_SHA" 'type == "object" and (.state | type) == "string" and (.headRefOid | type) == "string"
  and (.headRefOid | test($re)) and (.baseRefName | type) == "string" and (.labels | type) == "array"
  and (.reviews | type) == "array" and (.statusCheckRollup | type) == "array"' >/dev/null 2>&1 <<<"$pj" \
  || hold ci "malformed PR data from GitHub"
case "$(jq -r .state <<<"$pj")" in
  MERGED) echo "GATE=skip REASON=merged"; echo "DETAIL=already merged"; done_ '[]' 0 ;;
  CLOSED) echo "GATE=skip REASON=closed"; echo "DETAIL=closed without merging"; done_ '[]' 0 ;;
  OPEN) ;;
  *) hold ci "unknown PR state" ;;
esac
head="$(jq -r .headRefOid <<<"$pj")"; base="$(jq -r .baseRefName <<<"$pj")"
[[ "$base" =~ ^[A-Za-z0-9_./-]+$ ]] || hold ci "unexpected base branch name"

# 1. CI green on the head commit
ci="$(jq -r '[.statusCheckRollup[] | (.conclusion // .state // "")] as $c
  | if ($c | length) == 0 then "none" elif all($c[]; IN("SUCCESS", "NEUTRAL", "SKIPPED")) then "green" else "not green" end' <<<"$pj")"
[ "$ci" = green ] || hold ci "CI is $ci on ${head:0:7}"

# 2. Sentinel APPROVE on the head commit (latest Sentinel verdict wins)
sv="$(jq -r '[.reviews[] | select((.body | type) == "string")
  | (.body | capture("^\\[Sentinel\\] Round [1-3]/3 · (?<v>APPROVE|CHANGES|ESCALATE)")) as $m
  | {v: $m.v, at: (.submittedAt // ""), c: (.commit.oid // "")}] | sort_by(.at) | last
  | if . == null then "none -" else "\(.v) \(if .c == "" then "-" else .c end)" end' <<<"$pj")"
read -r verdict on <<<"$sv"
[ "$verdict" != none ] || hold sentinel "no Sentinel verdict on the PR"
[ "$verdict" = APPROVE ] || hold sentinel "latest Sentinel verdict is $verdict"
[ "$on" = "$head" ] || hold sentinel "approval is on ${on:0:7}, head is ${head:0:7}"

# 3. labels
jq -e '.ticket.labels | index("agent-ok") != null' >/dev/null <<<"$input" || hold labels "ticket is not agent-ok"
jq -e '.ticket.labels | index("human") == null' >/dev/null <<<"$input" || hold labels "ticket is labeled human"
jq -e '[.labels[] | (.name // "")] | index("customer-facing") == null' >/dev/null <<<"$pj" || hold labels "PR is labeled customer-facing"

# 4. settings
[ ! -e "$pause" ] || hold settings "express paused after a red main CI (delete logs/express-paused to resume)"
settings="$(jq -r .doc <<<"$input" | bash "$here/settings.sh" 2>/dev/null)" || hold settings "settings.sh failed"
mode="$({ grep -E '^MODE=' <<<"$settings" || true; } | head -1 | cut -d= -f2)"
lc_repo="$(tr '[:upper:]' '[:lower:]' <<<"$repo")"
set_="$(awk -v r="$lc_repo" '$1 == "REPO" && tolower($2) == r { s = $3 } END { print s }' <<<"$settings")"
lane=""
case "${set_:-guarded}" in
  prototype) lane=prototype ;;
  express) [ "$mode" = express ] || hold settings "repo is express but the mode is ${mode:-unreadable}" ;;
  *) hold settings "repo is ${set_:-guarded} (unlisted means guarded)" ;;
esac

# 5. risk
risk="$(bash "$here/risk-check.sh" "$repo" "$pr" ${lane:+"$lane"} 2>/dev/null)" \
  || hold risk "$({ grep -E '^REASON=' <<<"$risk" || echo "REASON=risk-check failed"; } | head -1 | cut -d= -f2-)"

# Merge: --match-head-commit refuses if anything was pushed after the checks.
gh pr merge "$pr" --repo "$repo" --squash --match-head-commit "$head" --body "Merged-by: merge-gate" >/dev/null 2>&1 \
  || hold merge "gh pr merge refused (head moved, conflict or branch protection)"
msha="$(gh pr view "$pr" --repo "$repo" --json mergeCommit 2>/dev/null | jq -r '.mergeCommit.oid // ""' 2>/dev/null || true)"
[[ "$msha" =~ $RE_SHA ]] || msha="-"
printf '%s\t[Overwatch] Auto-merged %s#%s\n' "$now" "$repo" "$pr" >> "$log"
printf '%s\tmerged\t%s\t%s\t%s\t%s\t%s\t%s\n' "$now" "$repo" "$pr" "$head" "$msha" "$ticket" "$base" >> "$state"
echo "GATE=merge REASON=all-checks"; echo "DETAIL=squash ${msha:0:7} of head ${head:0:7}${lane:+ (prototype lane)}"
done_ "$(action "$ticket" Done "[Overwatch] Auto-merged $repo#$pr (squash ${msha:0:7}, head ${head:0:7}). All 5 merge-gate checks passed; $base CI is checked on the next dispatch run.")" 0
