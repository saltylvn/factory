#!/usr/bin/env bash
# Counts Sentinel finding categories across reviews, so repeat mistakes show up as numbers.
# Reads a JSON array of {body, at, repo, pr} on stdin. Only bodies that START with
# "[Sentinel] Round N/3" count, so tags quoted or typed by others never count.
# A slug counts once per review (a finding listed as a FAIL line and a numbered fix is one).
# Slugs come from playbook/patterns/review-categories.md; unknown slugs are ignored.
# Output, one line per slug, most frequent first:  <slug>\t<count>\t<repo#pr,...>
# Env: FINDINGS_CATEGORIES overrides the categories file path.  Exit 2 on bad input.
set -euo pipefail
die() { echo "findings.sh: $*" >&2; exit 2; }
root="$(cd "$(dirname "$0")/../../.." && pwd)"
cats_file="${FINDINGS_CATEGORIES:-$root/playbook/patterns/review-categories.md}"
[[ -r "$cats_file" ]] || die "categories file not found: $cats_file"

# Slugs are the list items that start with a backticked slug: "- `tests-missing` — ...".
slugs="$(sed -n 's/^- `\([a-z0-9-]*\)`.*/\1/p' "$cats_file" | jq -Rsc 'split("\n") | map(select(length > 0))')"
[[ "$slugs" != "[]" ]] || die "no slugs in $cats_file"

input="$(cat)"
jq -r --argjson slugs "$slugs" '
  if type != "array" then error("not an array") else . end
  | map(
      if type == "object" and (.body | type) == "string" and (.repo | type) == "string"
         and ((.pr | type) == "number" or (.pr | type) == "string")
      then . else error("each item needs string body, string repo and pr") end)
  | [ .[]
      | select(.body | test("^\\[Sentinel\\] Round [0-9]+/3"))
      | . as $r
      | [ .body | scan("\\[cat:([a-z0-9-]+)\\]") | .[0] ] | unique | .[]
      | select(IN($slugs[]))
      | {slug: ., ref: "\($r.repo)#\($r.pr)"} ]
  | group_by(.slug)
  | map({slug: .[0].slug, count: length, refs: (map(.ref) | unique | join(","))})
  | sort_by(-.count, .slug)
  | .[] | "\(.slug)\t\(.count)\t\(.refs)"' <<<"$input" 2>/dev/null \
  || die "input must be a JSON array of {body, at, repo, pr}"
