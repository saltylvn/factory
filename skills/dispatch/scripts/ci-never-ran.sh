#!/usr/bin/env bash
# Did every failed check run on a PR fail before it started a step? (GH-213: the Actions billing block, a spending
# limit or a runner outage refuses the job, so the red says nothing about the code.)
# Usage: ci-never-ran.sh <owner/repo>   stdin: the PR's statusCheckRollup (gh pr list --json statusCheckRollup)
# Exit 0 = there is at least one failed check and every one never ran: its job has no steps, or its annotations carry
#          the platform's billing or spending-limit message.
#      1 = anything else (a real failed step, a failed status that is not a job, no failure at all, or a lookup that
#          could not be made: fail closed, the PR stays red). 2 = bad usage. Read-only: GET requests through gh api.
set -euo pipefail
repo="${1:-}"
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || { echo "usage: ci-never-ran.sh <owner/repo>" >&2; exit 2; }
failed="$(jq -r '(if type == "array" then . else [] end)[]
                 | select((.conclusion // .state // "") | test("FAILURE|ERROR|CANCELLED|TIMED_OUT"))
                 | ((.detailsUrl // "") | capture("/actions/runs/[0-9]+/job/(?<id>[0-9]+)$").id? // "x")' 2>/dev/null)" || exit 1
[ -n "$failed" ] || exit 1
while IFS= read -r id; do
  [[ "$id" =~ ^[0-9]+$ ]] || exit 1                      # a failure that is not an Actions job
  job="$(gh api --hostname github.com "repos/$repo/actions/jobs/$id" 2>/dev/null)" || exit 1
  steps="$(jq -r '.steps | if type == "array" then length else "bad" end' <<<"$job" 2>/dev/null)" || exit 1
  [ "$steps" = 0 ] && continue
  [ "$steps" != bad ] || exit 1
  ann="$(gh api --hostname github.com "repos/$repo/check-runs/$id/annotations" 2>/dev/null)" || exit 1
  jq -e 'type == "array" and any(.[]; (.message // "") | test("payments have failed|spending limit"; "i"))' <<<"$ann" >/dev/null 2>&1 || exit 1
done <<<"$failed"
exit 0
