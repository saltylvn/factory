#!/usr/bin/env bash
# Intervention reason lines (playbook/patterns/accountability.md).
#   reason.sh line <OPS-N> <slug> [note]  prints "[Commander] Reason: <slug> · <note>" (no " · " without a note).
#     The note is collapsed to one line, control characters stripped, truncated to 120 characters.
#   reason.sh parse  reads a JSON array of {body, createdAt} on stdin and prints a JSON array of
#     {at, slug}, only for bodies that START with "[Commander] Reason: " and a known slug.
# Slugs are the "## Reasons" list items of accountability.md; `unexplained` is system-only and refused.
# Env: REASON_LIST overrides the list file path; TEST-ONLY (tests/reason.test.sh), never set it in skills or ops.
# Exit 2 on bad input.
set -euo pipefail
die() { echo "reason.sh: $*" >&2; exit 2; }
root="$(cd "$(dirname "$0")/../../.." && pwd)"
list="${REASON_LIST:-$root/playbook/patterns/accountability.md}"
[[ -r "$list" ]] || die "reason list not found: $list"

# Only items under "## Reasons" (up to the next heading): "- `missing-context` — ...".
slugs="$(awk '/^## /{on=($0=="## Reasons"); next} on' "$list" \
  | sed -n 's/^- `\([a-z0-9-]*\)`.*/\1/p' | { grep -vx 'unexplained' || true; } \
  | jq -Rsc 'split("\n") | map(select(length > 0))')" || die "cannot read slugs from $list"
[[ "$slugs" != "[]" ]] || die "no slugs in $list"

cmd="${1:-}"; [[ $# -gt 0 ]] && shift
case "$cmd" in
  line)
    [[ $# -ge 2 && $# -le 3 ]] || die "usage: reason.sh line <OPS-N> <slug> [note]"
    [[ "$1" =~ ^[A-Z]+-[0-9]+$ ]] || die "bad ticket id"
    [[ "$2" != "unexplained" ]] || die "unexplained is system-only; the Commander never gives it"
    jq -e --arg s "$2" --argjson slugs "$slugs" 'any($slugs[]; . == $s)' >/dev/null <<<'null' \
      || die "unknown reason slug (see $list)"
    jq -rn --arg s "$2" --arg n "${3:-}" '
      ($n | gsub("[\\r\\n\\t]+"; " ") | gsub("[[:cntrl:]]"; "") | gsub(" +"; " ")
          | sub("^ "; "") | .[0:120] | sub(" $"; "")) as $note
      | "[Commander] Reason: \($s)" + (if $note == "" then "" else " · \($note)" end)'
    ;;
  parse)
    [[ $# -eq 0 ]] || die "usage: reason.sh parse < comments.json"
    input="$(cat)"
    [[ "$input" =~ [^[:space:]] ]] || die "empty input"
    jq -c --argjson slugs "$slugs" '
      if type != "array" then error("not an array") else . end
      | map(if type == "object" and (.body | type) == "string" and (.createdAt | type) == "string"
            then . else error("each item needs string body and createdAt") end)
      | [ .[]
          | ([.body | capture("^\\[Commander\\] Reason: (?<s>[a-z0-9-]+)(?: · |\\n|$)").s][0]) as $s
          | select($s != null and any($slugs[]; . == $s))
          | {at: .createdAt, slug: $s} ]' <<<"$input" 2>/dev/null \
      || die "input must be a JSON array of {body, createdAt}"
    ;;
  *) die "usage: reason.sh line <OPS-N> <slug> [note] | reason.sh parse" ;;
esac
