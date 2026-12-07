#!/usr/bin/env bash
# Sentinel review-round counter. Reads the mission's comments as a JSON array of
# {body, createdAt} on stdin. Only comments that START with "[Sentinel] Round N/3"
# count, so text quoted or typed by others can never advance or reset the round.
#   round.sh current            -> round=1|2|3|exhausted
#   round.sh decide approve|changes -> round=<r> action=approve|changes|escalate
# Exit 2 on bad usage or input.
set -euo pipefail
MAX=3
cmd="${1:-}"; verdict="${2:-}"
die() { echo "round.sh: $*" >&2; exit 2; }
case "$cmd" in current) ;; decide) case "$verdict" in approve|changes) ;; *) die "verdict must be approve or changes";; esac ;; *) die "usage: round.sh current | decide approve|changes";; esac

input="$(cat)"
last="$(jq -er --argjson max "$MAX" '
  if type != "array" then error("not an array") else . end
  | [ .[] | (.body // "") | capture("^\\[Sentinel\\] Round (?<n>[0-9]+)/\($max)") | .n | tonumber ]
  | max // 0' <<<"$input" 2>/dev/null)" || die "input must be a JSON array of comments"

if [ "$last" -ge "$MAX" ]; then round=exhausted; else round=$((last + 1)); fi
[ "$cmd" = current ] && { echo "round=$round"; exit 0; }

if [ "$round" = exhausted ]; then action=escalate
elif [ "$verdict" = approve ]; then action=approve
elif [ "$round" -ge "$MAX" ]; then action=escalate
else action=changes; fi
echo "round=$round action=$action"
