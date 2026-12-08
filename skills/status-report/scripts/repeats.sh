#!/usr/bin/env bash
# REPEATS section of the status report: Sentinel finding categories seen twice or more in the
# last 30 days, across every repo in the registry, so a repeat mistake can become a rule.
# Read-only: gh pr list only (no gh api). Counting is done by skills/sentinel/scripts/findings.sh.
# Usage: repeats.sh [registry]   (default: ~/Builder/ops/projects.tsv; column 2 = owner/repo)
# Output: "REPEATS (n)" then "- <slug> ×<n> (<repo#pr>, …) → make it a rule" per slug,
#         or "REPEATS (0): none"; then "<repo>: unavailable" for each repo gh could not read.
# Env: REPEATS_NOW (epoch seconds) fixes the clock for tests.  Exit 2 on bad input.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
findings="$here/../../sentinel/scripts/findings.sh"
repos_file="${1:-${FACTORY_ROOT:-$HOME/Builder}/ops/projects.tsv}"
[[ -r "$repos_file" ]] || { echo "repos file not found: $repos_file" >&2; exit 2; }
command -v jq >/dev/null || { echo "jq is required" >&2; exit 2; }
now="${REPEATS_NOW:-$(date -u +%s)}"
[[ "$now" =~ ^[0-9]+$ ]] || { echo "REPEATS_NOW must be epoch seconds" >&2; exit 2; }

# PR reviews → findings.sh input ({body, at, repo, pr}), keeping only the last 30 days.
filter='
  [ .[] | .number as $n | .reviews[]?
    | select((.body | type) == "string" and (.submittedAt | type) == "string")
    | select((.submittedAt | sub("\\.[0-9]+"; "") | fromdateiso8601) >= ($now - 30*86400))
    | {body, at: .submittedAt, repo: $repo, pr: $n} ]'

all='[]'; unavailable=()
while IFS= read -r line || [[ -n "$line" ]]; do
  line="${line%%#*}"; repo="$(printf '%s' "$line" | cut -f2 | tr -d '[:space:]')"
  [[ -z "$repo" ]] && continue
  name="${repo##*/}"
  if ! json="$(gh pr list -R "$repo" --state all --limit 100 --json number,reviews 2>/dev/null)" \
     || ! items="$(jq -c --arg repo "$name" --argjson now "$now" "$filter" <<<"$json" 2>/dev/null)"; then
    unavailable+=("$name"); continue
  fi
  all="$(jq -c --argjson add "$items" '. + $add' <<<"$all")"
done < "$repos_file"

counts="$(bash "$findings" <<<"$all")"
repeats="$(awk -F'\t' '$2 >= 2 { r=$3; gsub(",", ", ", r); printf "- %s ×%d (%s) → make it a rule\n", $1, $2, r }' <<<"$counts")"
if [[ -n "$repeats" ]]; then
  echo "REPEATS ($(grep -c . <<<"$repeats"))"
  echo "$repeats"
else
  echo "REPEATS (0): none"
fi
for r in ${unavailable[@]+"${unavailable[@]}"}; do echo "$r: unavailable"; done
