#!/usr/bin/env bash
# GitHub half of the status report: open PRs and CI state across watched repos. Read-only (gh pr list only).
# Usage: status-report-github.sh [registry]   (default: ~/Builder/ops/projects.tsv; column 2 = owner/repo)
# Output: one line per open PR, "repo | unavailable" for repos gh can't read, then a totals line.
set -euo pipefail

repos_file="${1:-${FACTORY_ROOT:-$HOME/Builder}/ops/projects.tsv}"
[[ -r "$repos_file" ]] || { echo "repos file not found: $repos_file" >&2; exit 2; }
command -v jq >/dev/null || { echo "jq is required" >&2; exit 2; }

# CI: failed runs that never started a step (GH-213: the Actions billing block) → "unavailable (billing)", not FAIL;
# any failure-like result → FAIL; else anything unfinished → pending; else pass; no checks → none.
filter='
  def ci_raw: [ .statusCheckRollup[]? | (.conclusion // .state // "") as $r | (.status // "") as $s |
            if ($r|test("FAILURE|ERROR|TIMED_OUT|CANCELLED|ACTION_REQUIRED|STARTUP_FAILURE")) then "FAIL"
            elif ($s != "" and $s != "COMPLETED") or ($r|test("PENDING|EXPECTED")) or ($r == "" and $s == "") then "pending"
            else "pass" end ] as $c
          | if ($c|length) == 0 then "none" elif ($c|index("FAIL")) then "FAIL" elif ($c|index("pending")) then "pending" else "pass" end;
  def ci: if .ciNeverRan then "unavailable (billing)" else ci_raw end;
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
  # mark the PRs whose failed runs never ran (a lookup per failing PR; fails closed to FAIL)
  marked="[]"
  while IFS= read -r one; do
    [[ -n "$one" ]] || continue
    if jq -e '[.statusCheckRollup[]? | (.conclusion // .state // "") | select(test("FAILURE|ERROR|CANCELLED|TIMED_OUT"))] | length > 0' <<<"$one" >/dev/null \
       && jq -c '.statusCheckRollup' <<<"$one" | bash "$(dirname "${BASH_SOURCE[0]}")/../../dispatch/scripts/ci-never-ran.sh" "$repo"; then
      one="$(jq -c '.ciNeverRan = true' <<<"$one")"
    fi
    marked="$(jq -c --argjson o "$one" '. + [$o]' <<<"$marked")"
  done < <(jq -c '.[]' <<<"$json")
  json="$marked"
  lines="$(jq -r --arg repo "$repo" "$filter" <<<"$json")"
  [[ -z "$lines" ]] && continue
  echo "$lines"
  prs=$((prs + $(grep -c . <<<"$lines")))
  failing=$((failing + $(grep -c '| CI FAIL |' <<<"$lines" || true)))
done < "$repos_file"

echo "open PRs: $prs · CI failing: $failing · repos unavailable: $unavailable"
