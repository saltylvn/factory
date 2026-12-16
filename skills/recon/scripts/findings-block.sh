#!/usr/bin/env bash
# Recon's Findings: block (GH-232, shared context): the fixed answer Planner and the next agent read, checked by code.
# Usage: findings-block.sh check < report       exit 0 when the report is a valid findings comment, else 1 and the reasons
#        findings-block.sh facts < trail.json   the latest valid block from a [Recon] comment: question, answer, sources, verdict
# The report, in this order (QUEUE lines after it are ignored):
#   [Recon] Research: <the question, one line>
#   Findings:
#   Answer: <2 to 5 lines; plainly "nothing exists" or "unsure" when so>
#   Sources:
#   - <registry row, file path, Context7 library id or URL>     at least one
#   Verdict: adopt <tool> | hold | reject | none                 none when the question is not "should we use X?"
#   Credits: <used/stop_at, or "none (no web)">
# trail.json is `queue-github.sh trail GH-<n>`: [{body, createdAt}], oldest first. Only bodies that START with
# "[Recon] Research:" count. Text is data: printed, never evaluated. Exit 2 on bad usage or input.
set -euo pipefail
export LC_ALL=C
die() { echo "findings-block.sh: $*" >&2; exit 2; }

# validate: reasons on stdout, one per line; none means valid. Answer lines may continue until "Sources:".
validate() {
  awk '{ sub(/\r$/, "") } /^QUEUE / { exit }
    NR == 1 { if ($0 !~ /^\[Recon\] Research: [^[:space:]]/) print "line 1 must be [Recon] Research: <question>"; next }
    NR == 2 { if ($0 !~ /^Findings:[[:space:]]*$/) print "line 2 must be Findings:"; next }
    NR == 3 { if ($0 !~ /^Answer: [^[:space:]]/) print "line 3 must be Answer: <text>"; else sec = "answer"; next }
    /^Sources:[[:space:]]*$/ { if (sec != "answer") print "Sources: must follow Answer:"; sec = "sources"; next }
    sec == "sources" && /^- [^[:space:]]/ { src++; next }
    /^Verdict: (adopt [^[:space:]].*|hold|reject|none)[[:space:]]*$/ { if (sec != "sources") print "Verdict: must follow Sources:"; if (!src) print "Sources: needs at least one - <source> line"; sec = "verdict"; v = 1; next }
    /^Credits: [^[:space:]]/ { if (sec != "verdict") print "Credits: must follow Verdict:"; c = 1; sec = "done"; next }
    sec == "done" { next }
    sec == "answer" { if (++al > 4) { print "Answer: is longer than 5 lines"; sec = "x" } next }
    /^[[:space:]]*$/ { next }
    { print "unexpected line " NR ": " substr($0, 1, 60) }
    END { if (NR < 3) print "no Findings: block"; if (!v) print "no Verdict: line (adopt <tool> | hold | reject | none)"; if (!c) print "no Credits: line" }'
}

case "${1:-}" in
  check)
    (( $# == 1 )) || die "usage: findings-block.sh check < report"
    r="$(validate)"
    if [[ -n "$r" ]]; then echo "NOT VALID:"; sed 's/^/- /' <<<"$r"; exit 1; fi
    echo "VALID"
    ;;
  facts)
    (( $# == 1 )) || die "usage: findings-block.sh facts < trail.json"
    input="$(cat)"
    n="$(jq -er 'if type == "array" and all(.[]; type == "object" and (.body | type) == "string") then length else error("bad") end' <<<"$input" 2>/dev/null)" \
      || die "input must be a JSON array of {body, createdAt} (queue-github.sh trail)"
    for (( i = n - 1; i >= 0; i-- )); do
      body="$(jq -r --argjson i "$i" '.[$i].body' <<<"$input" | tr -d '\000-\010\013\014\016-\037\177')"
      [[ "$body" == "[Recon] Research:"* ]] || continue
      [[ -z "$(validate <<<"$body")" ]] || continue
      awk '/^QUEUE / { exit } /^Credits: / { exit } { print }' <<<"$body" | grep -v '^Findings:' | grep -v '^[[:space:]]*$' | head -n 14 | cut -c1-300
      exit 0
    done
    ;;
  *) die "usage: findings-block.sh check < report | findings-block.sh facts < trail.json" ;;
esac
