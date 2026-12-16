#!/usr/bin/env bash
# Definition of ready for a ticket (GH-230, shared context): a builder can start from the ticket alone.
# Usage: ticket-ready.sh [ticket.json]    the `queue-github.sh show GH-<n>` shape, from the file or stdin
# Ready when the description has all three:
#   - an **Acceptance criteria** heading with at least one bullet under it  (what done means)
#   - an **Area:** line naming at least one backticked repo path           (where the work is; the brief reads it)
#   - a **Context:** paragraph of 1 to 150 words                           (the design facts the build needs, so the
#                                                                            design doc becomes reference, not a read)
# Prints READY, or NOT READY with one "- <reason>" line per gap. Exit 0 ready, 1 not ready, 2 bad usage or not a ticket.
# Read-only and pure: ticket text is parsed with jq and awk, never evaluated or echoed back.
set -euo pipefail
export LC_ALL=C
(( $# <= 1 )) || { echo "usage: ticket-ready.sh [ticket.json]" >&2; exit 2; }
if (( $# == 1 )); then [[ -f "$1" ]] || { echo "ticket-ready.sh: no such file: $1" >&2; exit 2; }; json="$(cat "$1")"; else json="$(cat)"; fi
desc="$(jq -er 'if type == "object" and (.description | type == "string") then .description else error("not a ticket") end' <<<"$json" 2>/dev/null)" \
  || { echo "ticket-ready.sh: not a ticket (needs a description string)" >&2; exit 2; }
desc="$(tr -d '\r' <<<"$desc")"
gaps=()
# Acceptance criteria: the heading, then a "- " or "* " bullet before the next bold heading.
awk 'tolower($0) ~ /^[[:space:]]*\*\*acceptance criteria/ { on = 1; next }
     on && /^[[:space:]]*\*\*[A-Za-z]/ { exit }
     on && /^[[:space:]]*[-*] / { found = 1; exit } END { exit !found }' <<<"$desc" \
  || gaps+=("no Acceptance criteria bullets under an **Acceptance criteria** heading")
area="$(awk 'tolower($0) ~ /^[[:space:]]*\*\*area:?\*\*/ { print; exit }' <<<"$desc")"
if [[ -z "$area" ]]; then gaps+=("no **Area:** line")
elif ! grep -qE '`[A-Za-z0-9._@+-][A-Za-z0-9._/*@+-]*`' <<<"$area" || grep -qE '`(/|[^`]*\.\.)' <<<"$area"; then
  gaps+=("the **Area:** line names no backticked repo path (relative, no ..)")
fi
words="$(awk 'tolower($0) ~ /^[[:space:]]*\*\*context:?\*\*/ { on = 1; sub(/^[[:space:]]*\*\*[Cc]ontext:?\*\*:?/, "") }
              on && /^[[:space:]]*$/ { exit } on { n += NF } END { print (on ? n + 0 : -1) }' <<<"$desc")"
if (( words < 0 )); then gaps+=("no **Context:** paragraph (at most 150 words: the design facts the build needs)")
elif (( words == 0 )); then gaps+=("the **Context:** paragraph is empty")
elif (( words > 150 )); then gaps+=("the **Context:** paragraph is $words words, over 150: keep the facts, link the design doc for the rest"); fi
if (( ${#gaps[@]} == 0 )); then echo READY; exit 0; fi
echo "NOT READY"; printf -- '- %s\n' "${gaps[@]}"; exit 1
