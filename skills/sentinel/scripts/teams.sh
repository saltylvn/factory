#!/usr/bin/env bash
# Merges Team Alpha, Team Bravo and Sentinel's own check reports into labelled findings for
# the one signed verdict. Reads a JSON array of {team: alpha|bravo|sentinel, report} on stdin.
# Reports are data: only lines that START with "PASS" or "FAIL" count; everything else is ignored.
# Output: first every "AC<n> PASS|FAIL|GAP ..." line, untouched; then one line per FAIL, in report
# order:  FAIL [cat:<slug>] [<who found it>] <evidence>
#   - the same slug + evidence from several reports is listed once, naming each finder;
#   - unknown or missing slugs become "other" (slugs from playbook/patterns/review-categories.md);
#   - evidence is single-line, control characters removed, cut to 300 characters.
# Exit 0 ok · 2 bad input · 3 a Team report had no PASS/FAIL lines (findings still printed:
# Sentinel checks that Team's scope itself). Env: FINDINGS_CATEGORIES overrides the categories file.
set -euo pipefail
die() { echo "teams.sh: $*" >&2; exit 2; }
root="$(cd "$(dirname "$0")/../../.." && pwd)"
cats_file="${FINDINGS_CATEGORIES:-$root/playbook/patterns/review-categories.md}"
[[ -r "$cats_file" ]] || die "categories file not found: $cats_file"
slugs="$(sed -n 's/^- `\([a-z0-9-]*\)`.*/\1/p' "$cats_file" | jq -Rsc 'split("\n") | map(select(length > 0))')"
[[ "$slugs" != "[]" ]] || die "no slugs in $cats_file"

input="$(cat)"
jq -e '
  type == "array" and length > 0
  and all(.[]; type == "object" and (.team | IN("alpha", "bravo", "sentinel")) and (.report | type) == "string")' \
  <<<"$input" >/dev/null 2>&1 || die "input must be a non-empty JSON array of {team: alpha|bravo|sentinel, report}"

# Per-criterion lines ("AC<n> PASS|FAIL|GAP <evidence>", OPS-139) pass through untouched, first,
# in report order; ac-lines.sh parses them from the posted review. They are not PASS/FAIL checks.
jq -r '.[] | .report | split("\n")[] | select(test("^AC[1-9][0-9]* (PASS|FAIL|GAP)(\\s|$)"))' <<<"$input"

# shellcheck disable=SC2016
jq -r --argjson slugs "$slugs" '
  def who: {alpha: "Team Alpha", bravo: "Team Bravo", sentinel: "Sentinel"}[.];
  def clean: gsub("[[:cntrl:]]"; " ") | gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "") | .[0:300];
  [ .[] | (.team | who) as $who
    | .report | split("\n")[] | select(test("^FAIL(\\s|$)"))
    | sub("^FAIL\\s*"; "")
    | (capture("^\\[cat:(?<s>[^\\]]*)\\]") // {s: ""}).s as $s
    | {slug: (if IN($slugs[]; $s) then $s else "other" end),
       text: (sub("^\\[cat:[^\\]]*\\]"; "") | clean), who: $who} ]
  | reduce .[] as $f ([];
      (map(.slug == $f.slug and .text == $f.text) | index(true)) as $i
      | if $i == null then . + [{slug: $f.slug, text: $f.text, who: [$f.who]}]
        else .[$i].who |= (if index([$f.who]) then . else . + [$f.who] end) end)
  | .[] | "FAIL [cat:\(.slug)] [\(.who | join(", "))] \(.text)"' <<<"$input"

missing="$(jq -r '[.[] | select(.team != "sentinel")
  | select([.report | split("\n")[] | select(test("^(PASS|FAIL)(\\s|$)"))] | length == 0) | .team] | join(",")' <<<"$input")"
if [[ -n "$missing" ]]; then echo "teams.sh: no PASS/FAIL lines from: $missing (check that scope yourself)" >&2; exit 3; fi
