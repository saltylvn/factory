#!/usr/bin/env bash
# Per-criterion results from one Sentinel review body (a requirements traceability matrix row each).
# Reads the review body as text on stdin. Only lines that START with "AC<n> PASS|FAIL|GAP" count
# (n >= 1, upper case, one space), so AC text quoted, indented or inside another line never counts.
# Output, sorted by n:  [{"n":1,"result":"PASS|FAIL|GAP","evidence":"..."}]
#   - evidence is the rest of the line, control characters removed, trimmed, cut to 200 characters;
#   - the same n twice with the same result is listed once (first evidence wins);
#   - no AC lines -> [] (the acceptance record builder turns missing criteria into gaps).
# Exit 0 ok · 2 the same n with different results (the review contradicts itself).
set -euo pipefail
die() { echo "ac-lines.sh: $*" >&2; exit 2; }

out="$(jq -Rsc '
  def clean: gsub("[[:cntrl:]]"; "") | sub("^\\s+"; "") | sub("\\s+$"; "") | .[0:200];
  [ split("\n")[]
    | capture("^AC(?<n>[1-9][0-9]*) (?<result>PASS|FAIL|GAP)(?<rest>(\\s.*)?)$")
    | {n: (.n | tonumber), result, evidence: (.rest | clean)} ]
  | group_by(.n)
  | if any(.[]; (map(.result) | unique | length) > 1)
    then error("conflict: " + ([.[] | select((map(.result) | unique | length) > 1) | .[0].n | tostring] | join(",")))
    else map(.[0]) end')" 2>/dev/null || die "the same criterion has different results (AC lines contradict)"
printf '%s\n' "$out"
