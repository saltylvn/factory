#!/usr/bin/env bash
# Breacher's Handoff: block (GH-231, shared context): the fixed facts the next agent needs, checked by code.
# Usage: handoff.sh check < report        exit 0 when the report ends its text with one valid block, else 1 and the reasons
#        handoff.sh facts < trail.json    the latest valid block from a [Breacher] comment, facts only (no Friction line)
# The block, at most 10 lines including its header, in this order:
#   Handoff:
#   Files: <changed paths, comma separated>
#   AC1 → <test name or check command>        one line per criterion, numbered from 1 in order; "->" also accepted;
#   AC2 → none (<why>)                        "none (<why>)" when no test can prove it
#   Commands: <commands run and their result>
#   Friction: <what slowed you, or none>
# trail.json is `queue-github.sh trail GH-<n>`: [{body, createdAt}], oldest first. Only bodies that START with
# "[Breacher]" count, so a block quoted by anyone else never counts. Text is data: printed, never evaluated.
# Why: Sentinel gets Breacher's facts (files, tests, commands), never its reasoning; a fix round gets the last facts.
# Exit 2 on bad usage or input. Design: playbook/design/shared-context.md.
set -euo pipefail
export LC_ALL=C
die() { echo "handoff.sh: $*" >&2; exit 2; }
MAX=10

# block: the lines from the last "Handoff:" line to the end, QUEUE lines and trailing blank lines dropped.
block() {
  awk '{ sub(/\r$/, "") } /^Handoff:[[:space:]]*$/ { n = 0; found = 1 } found { l[++n] = $0 }
       END { if (!found) exit; while (n > 0 && (l[n] ~ /^[[:space:]]*$/ || l[n] ~ /^QUEUE /)) n--; for (i = 1; i <= n; i++) print l[i] }'
}
# validate: reasons on stdout, one per line; none means valid.
validate() {
  awk -v max="$MAX" '
    NR == 1 { if ($0 !~ /^Handoff:[[:space:]]*$/) print "no Handoff: line"; next }
    { n++ }
    n == 1 { if ($0 !~ /^Files: [^[:space:]]/) print "line 2 must be Files: <paths>"; next }
    /^AC[1-9][0-9]* (→|->) [^[:space:]]/ { k++; split($1, a, "C"); if (a[2] + 0 != k) print "criteria must be numbered AC1, AC2, ... in order"; if (cmd) print "AC lines go before Commands:"; next }
    /^Commands: [^[:space:]]/ { if (cmd++) print "more than one Commands: line"; if (k == 0) print "at least one AC<n> line before Commands:"; next }
    /^Friction: [^[:space:]]/ { fr = NR; if (!cmd) print "Commands: comes before Friction:"; next }
    { print "unexpected line " NR ": " substr($0, 1, 60) }
    END {
      if (NR == 0) { print "no Handoff: block"; exit }
      if (NR > max) print "block has " NR " lines (at most " max ")"
      if (!cmd) print "no Commands: line"
      if (!fr) print "no Friction: line"
      else if (fr != NR) print "Friction: must be the last line"
    }'
}

case "${1:-}" in
  check)
    (( $# == 1 )) || die "usage: handoff.sh check < report"
    b="$(block)"
    if [[ -z "$b" ]]; then echo "NOT VALID: no Handoff: block"; exit 1; fi
    r="$(validate <<<"$b")"
    if [[ -n "$r" ]]; then echo "NOT VALID:"; sed 's/^/- /' <<<"$r"; exit 1; fi
    echo "VALID"
    ;;
  facts)
    (( $# == 1 )) || die "usage: handoff.sh facts < trail.json"
    input="$(cat)"
    n="$(jq -er 'if type == "array" and all(.[]; type == "object" and (.body | type) == "string") then length else error("bad") end' <<<"$input" 2>/dev/null)" \
      || die "input must be a JSON array of {body, createdAt} (queue-github.sh trail)"
    # Newest first: the first [Breacher] comment with a valid block wins.
    for (( i = n - 1; i >= 0; i-- )); do
      body="$(jq -r --argjson i "$i" '.[$i].body' <<<"$input" | tr -d '\000-\010\013\014\016-\037\177')"
      [[ "$body" == "[Breacher]"* ]] || continue
      b="$(block <<<"$body")"
      [[ -n "$b" && -z "$(validate <<<"$b")" ]] || continue
      grep -E '^(Files: |AC[1-9][0-9]* (→|->) |Commands: )' <<<"$b" | cut -c1-300
      exit 0
    done
    ;;
  *) die "usage: handoff.sh check < report | handoff.sh facts < trail.json" ;;
esac
