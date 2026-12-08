#!/usr/bin/env bash
# Formats the NEEDS COMMANDER digest for /status-report. Input on stdin: JSON array of
# {id, since (ISO, when it entered Needs Commander), agent, decision, recommended}.
#   needs-commander.sh section -> "NEEDS COMMANDER (n)" + one line per ticket, oldest first
#   needs-commander.sh push    -> "n decisions waiting: SLTY-a, …", or nothing when empty
# Text fields are data: collapsed to one line and truncated, never evaluated. Exit 2 = bad input.
set -euo pipefail
MAXLINE=120; MAXIDS=5
die() { echo "needs-commander.sh: $*" >&2; exit 2; }
cmd="${1:-}"; case "$cmd" in section|push) ;; *) die "usage: needs-commander.sh section|push";; esac

sorted="$(jq -ec '
  if type != "array" then error("not an array") else . end
  | map(if (.id | type) == "string" and (.id | test("^[A-Z]+-[0-9]+$"))
           and (.since | type) == "string" and (.since | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T"))
        then . else error("bad item") end)
  | sort_by(.since, (.id | split("-")[1] | tonumber))' 2>/dev/null)" || die "input must be a JSON array of {id, since, agent, decision, recommended}"
n="$(jq 'length' <<<"$sorted")"

if [ "$cmd" = push ]; then
  [ "$n" -eq 0 ] && exit 0
  jq -r --argjson max "$MAXIDS" '
    (length) as $n
    | "\($n) decision\(if $n == 1 then "" else "s" end) waiting: "
      + ([.[:$max][].id] | join(", ")) + (if $n > $max then ", …" else "" end)' <<<"$sorted"
  exit 0
fi

[ "$n" -eq 0 ] && { echo "NEEDS COMMANDER (0): none"; exit 0; }
echo "NEEDS COMMANDER ($n)"
jq -r --argjson max "$MAXLINE" '
  def one: tostring | gsub("[\\s]+"; " ") | ltrimstr(" ") | rtrimstr(" ");
  .[] | (.recommended // "" | one) as $rec
  | "- \(.id) \(.decision // "" | one) → rec: \(if $rec == "" then "none given" else $rec end) [\(.agent // "?" | one)]"
  | if length > $max then .[:($max - 1)] + "…" else . end' <<<"$sorted"
