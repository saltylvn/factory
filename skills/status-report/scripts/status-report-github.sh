#!/usr/bin/env bash
# GitHub half of the status report: open PRs and CI state across watched repos. Read-only (gh pr list only).
# Usage: status-report-github.sh [registry]   (default: ~/Builder/ops/projects.tsv; column 2 = owner/repo)
# Output: one line per open PR, "repo | unavailable" for repos gh can't read, then a totals line.
set -euo pipefail

repos_file="${1:-${FACTORY_ROOT:-$HOME/Builder}/ops/projects.tsv}"
[[ -r "$repos_file" ]] || { echo "repos file not found: $repos_file" >&2; exit 2; }
command -v jq >/dev/null || { echo "jq is required" >&2; exit 2; }

# CI: any failure-like result → FAIL; else anything unfinished → pending; else pass; no checks → none.
filter='
  def ci: [ .statusCheckRollup[]? | (.conclusion // .state // "") as $r | (.status // "") as $s
            | ((.detailsUrl // "") | (capture($jre)? // {id: ""}) | .id) as $j |
            if ($r|test("FAILURE|ERROR|TIMED_OUT|CANCELLED|ACTION_REQUIRED|STARTUP_FAILURE")) then
              (if ($r|test("CANCELLED")|not) and any($never[]; . == $j) then "unavailable" else "FAIL" end)
            elif ($s != "" and $s != "COMPLETED") or ($r|test("PENDING|EXPECTED")) or ($r == "" and $s == "") then "pending"
            else "pass" end ] as $c
          | if ($c|length) == 0 then "none" elif ($c|index("FAIL")) then "FAIL" elif ($c|index("unavailable")) then "unavailable (never ran: billing or runner)" elif ($c|index("pending")) then "pending" else "pass" end;
  def review: {"APPROVED":"approved","CHANGES_REQUESTED":"changes requested","REVIEW_REQUIRED":"review required"}[.reviewDecision // ""] // "-";
  .[] | "\($repo) #\(.number) \(.title) | CI \(ci) | \(review)\(if .isDraft then " | draft" else "" end) | \(.url)"'

prs=0; failing=0; unavailable=0
while IFS= read -r repo || [[ -n "$repo" ]]; do
  repo="${repo%%#*}"; repo="$(printf '%s' "$repo" | cut -f2)"; repo="$(printf '%s' "$repo" | tr -d '[:space:]')"
  [[ -z "$repo" ]] && continue
  if ! json="$(gh pr list -R "$repo" --state open --limit 50 \
        --json number,title,url,isDraft,reviewDecision,statusCheckRollup 2>/dev/null)"; then
    echo "$repo | unavailable (gh could not read it: missing repo or no access)"
    unavailable=$((unavailable+1)); continue
  fi
  # A failed check whose job never ran a step (billing block, spending limit) is not a code failure (issue #213); an
  # unreadable job (no steps array, an error answer) stays a failure. Only a job URL on this repo's own Actions runs counts.
  jre="^https://github\\.com/$(sed 's/[.]/\\./g' <<<"$repo")/actions/runs/[0-9]+/job/(?<id>[0-9]+)$"
  never='[]'
  while IFS= read -r id; do
    [[ -n "$id" ]] || continue
    steps="$(gh api --hostname github.com "repos/$repo/actions/jobs/$id" --jq 'if (.steps | type) == "array" then (.steps | length) else "bad" end' 2>/dev/null)" || steps=""
    [[ "$steps" == 0 ]] && never="$(jq -c --arg i "$id" '. + [$i]' <<<"$never")"
  done < <(jq -r '.[] | .statusCheckRollup[]? | select((.conclusion // .state // "") | test("FAILURE|ERROR|TIMED_OUT")) | (.detailsUrl // "") | capture($jre)? | .id' --arg jre "$jre" <<<"$json" 2>/dev/null)
  lines="$(jq -r --arg repo "$repo" --arg jre "$jre" --argjson never "$never" "$filter" <<<"$json")"
  [[ -z "$lines" ]] && continue
  echo "$lines"
  prs=$((prs + $(grep -c . <<<"$lines")))
  failing=$((failing + $(grep -c '| CI FAIL |' <<<"$lines" || true)))
done < "$repos_file"

echo "open PRs: $prs · CI failing: $failing · repos unavailable: $unavailable"
