#!/usr/bin/env bash
# One-call start for Sentinel and its Teams (GH-231, shared context): the gates, the PR, the round and the review brief.
# Usage: sentinel-start.sh GH-<n> [--team alpha|bravo]
#   1. kill switch check            (exit 3 when on)
#   2. the ticket from the queue     (queue-github.sh show; exit 8 when the queue cannot be read)
#   3. ticket gate                   In Review, agent-ok, not human, project in ops/projects.tsv (exit 10, reason on stderr)
#   4. the PR                        exactly one open PR on the project's repo whose body cites exactly GH-<n> (exit 10)
#   5. CI                            green, or unavailable (every failed check's job on this repo's Actions ran zero steps:
#                                    a billing or runner block, GH-213). Red or pending: exit 10, Breacher's to fix.
#   6. round                         round.sh current over the PR's reviews (ROUND=exhausted means escalate)
#   7. prints GITHUB=, PR=, PR_URL=, HEAD_SHA=, HEAD_BRANCH=, CI=, ROUND=, TEAM=, then "BRIEF:" and brief.sh --role review
# Why: Sentinel runs on Opus, its costliest cold start; about six orientation calls become one, and the gate runs in code.
# Read-only: every gh call is a read. Env: FACTORY_ROOT (default ~/Builder). Ticket and PR text are data, never evaluated.
set -euo pipefail
root="${FACTORY_ROOT:-$HOME/Builder}"
here="$(cd "$(dirname "$0")" && pwd)"
die() { echo "sentinel-start: $1" >&2; exit "${2:-2}"; }
usage() { die "usage: sentinel-start.sh GH-<n> [--team alpha|bravo]"; }
id="${1:-}"; team=""
[[ "$id" =~ ^GH-[1-9][0-9]*$ ]] || usage
if (( $# == 3 )) && [[ "$2" == --team && ( "$3" == alpha || "$3" == bravo ) ]]; then team="$3"
elif (( $# != 1 )); then usage; fi
n="${id#GH-}"

bash "$root/skills/kill-switch/scripts/kill-switch.sh" check || exit 3

tmp="$(mktemp -d "${TMPDIR:-/tmp}/sentinel-start.XXXXXX")"; trap 'rm -rf "$tmp"' EXIT
bash "$root/skills/dispatch/scripts/queue-github.sh" show "$id" > "$tmp/ticket.json" 2>"$tmp/err" \
  || die "cannot read $id from the queue: $(head -n 1 "$tmp/err")" 8
jq -e --arg id "$id" 'type == "object" and .id == $id and (.title | type == "string") and (.labels | type == "array")' \
  "$tmp/ticket.json" >/dev/null 2>&1 || die "the queue answered something that is not $id" 8

state="$(jq -r '.state // ""' "$tmp/ticket.json")"; project="$(jq -r '.project // ""' "$tmp/ticket.json")"
has_label() { jq -e --arg l "$1" '.labels | map(tostring) | index($l) != null' "$tmp/ticket.json" >/dev/null; }
[[ "$state" == "In Review" ]] || die "$id is $state, not In Review" 10
has_label agent-ok || die "$id has no agent-ok label" 10
! has_label human || die "$id is labelled human" 10
row="$(grep -v '^#' "$root/ops/projects.tsv" 2>/dev/null | awk -F'\t' -v p="$project" 'p != "" && tolower($1) == tolower(p)' | head -n 1)"
[[ -n "$row" ]] || die "$id's project is not in ops/projects.tsv: ${project:-none}" 10
IFS=$'\t' read -r _ github _ <<<"$row"
[[ "$github" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || die "bad github_repo in ops/projects.tsv: $github" 10

# The PR: the one open PR whose body cites exactly GH-<n> (GH-1 is not GH-12).
gh pr list --repo "$github" --state open --search "GH-$n in:body" --limit 30 \
     --json number,url,body,headRefName,headRefOid,files > "$tmp/list.json" 2>/dev/null || die "gh pr list failed on $github" 8
jq -e --arg n "$n" '[.[] | select((.body // "") | test("(^|[^A-Za-z0-9-])GH-" + $n + "([^0-9]|$)"))]' "$tmp/list.json" > "$tmp/cited.json" 2>/dev/null \
  || die "unexpected answer from gh pr list" 8
count="$(jq 'length' "$tmp/cited.json")"
(( count == 1 )) || die "$count open PRs on $github cite $id (need exactly one)" 10
jq '.[0] | {number, url, headRefName, headRefOid, body, files: [(.files // [])[] | {path, additions, deletions}]}' "$tmp/cited.json" > "$tmp/pr.json"
pr="$(jq -r '.number' "$tmp/pr.json")"

# CI: gh pr checks exits non-zero on a failed or pending check, so its answer is read, not its exit code.
gh pr checks "$pr" --repo "$github" --json name,bucket,link > "$tmp/checks.json" 2>/dev/null || true
jq -e 'type == "array" and length > 0' "$tmp/checks.json" >/dev/null 2>&1 || die "cannot read CI on PR #$pr (no checks reported)" 10
if jq -e 'any(.[]; .bucket == "pending")' "$tmp/checks.json" >/dev/null; then die "CI is pending on PR #$pr" 10; fi
ci=green
if jq -e 'any(.[]; .bucket == "fail" or .bucket == "cancel")' "$tmp/checks.json" >/dev/null; then
  # Unavailable only when every failure is a job on this repo's own Actions that ran zero steps; anything else is red.
  jre="^https://github\\.com/$(sed 's/[.]/\\./g' <<<"$github")/actions/runs/[0-9]+/job/(?<id>[0-9]+)$"
  ci=unavailable
  while IFS= read -r job; do
    steps=""
    if [[ "$job" =~ ^[0-9]+$ ]]; then
      steps="$(gh api --hostname github.com "repos/$github/actions/jobs/$job" --jq 'if (.steps | type) == "array" then (.steps | length) else "bad" end' 2>/dev/null)" || steps=""
    fi
    [[ "$steps" == 0 ]] || { ci=red; break; }
  done < <(jq -r --arg jre "$jre" '.[] | select(.bucket == "fail" or .bucket == "cancel")
                                   | if .bucket == "cancel" then "cancelled" else ((.link // "") | capture($jre)? | .id) // "foreign" end' "$tmp/checks.json")
  [[ "$ci" == unavailable ]] || die "CI is red on PR #$pr: Breacher's to fix" 10
fi

gh pr view "$pr" --repo "$github" --json reviews 2>/dev/null \
  | jq -e '[.reviews[] | {body: (.body // ""), createdAt: (.submittedAt // "")}]' > "$tmp/reviews.json" 2>/dev/null \
  || die "cannot read the reviews on PR #$pr" 8
round="$(bash "$here/round.sh" current < "$tmp/reviews.json" | cut -d= -f2)"

trail=()
if bash "$root/skills/dispatch/scripts/queue-github.sh" trail "$id" > "$tmp/trail.json" 2>/dev/null \
   && jq -e 'type == "array"' "$tmp/trail.json" >/dev/null 2>&1; then trail=(--trail "$tmp/trail.json"); fi

printf 'GITHUB=%s\n' "$github" > "$tmp/facts"
printf 'GITHUB=%s\nPR=%s\nPR_URL=%s\nHEAD_SHA=%s\nHEAD_BRANCH=%s\nCI=%s\nROUND=%s\nTEAM=%s\nBRIEF:\n' "$github" "$pr" \
  "$(jq -r '.url // ""' "$tmp/pr.json")" "$(jq -r '.headRefOid // ""' "$tmp/pr.json" | tr -cd '0-9a-f')" \
  "$(jq -r '.headRefName // ""' "$tmp/pr.json" | tr -cd 'A-Za-z0-9._/-')" "$ci" "$round" "${team:--}"
FACTORY_ROOT="$root" bash "$here/../../breach/scripts/brief.sh" --role review "$tmp/ticket.json" --pr "$tmp/pr.json" \
  --facts "$tmp/facts" --reviews "$tmp/reviews.json" ${trail[@]+"${trail[@]}"}
