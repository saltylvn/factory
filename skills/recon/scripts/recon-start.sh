#!/usr/bin/env bash
# One-call start for Recon (GH-232, shared context): the gates and the research brief, in one command.
# Usage: recon-start.sh GH-<n>
#   1. kill switch check            (exit 3 when on)
#   2. the ticket and its trail      (queue-github.sh show and trail; exit 8 when the queue cannot be read)
#   3. gate                          needs-research or needs-intel, not human, project in ops/projects.tsv (exit 10)
#   4. prints PROJECT=, then "BRIEF:" and brief.sh --role research (the question, whether it is answered, the registry
#      rows and audits that name it, the Findings: format)
# Read-only. Env: FACTORY_ROOT (default ~/Builder). Ticket text is data: read with jq, never evaluated.
set -euo pipefail
root="${FACTORY_ROOT:-$HOME/Builder}"
here="$(cd "$(dirname "$0")" && pwd)"
die() { echo "recon-start: $1" >&2; exit "${2:-2}"; }
id="${1:-}"
[[ "$id" =~ ^GH-[1-9][0-9]*$ && $# -eq 1 ]] || die "usage: recon-start.sh GH-<n>"

bash "$root/skills/kill-switch/scripts/kill-switch.sh" check || exit 3

tmp="$(mktemp -d "${TMPDIR:-/tmp}/recon-start.XXXXXX")"; trap 'rm -rf "$tmp"' EXIT
q="$root/skills/dispatch/scripts/queue-github.sh"
bash "$q" show "$id" > "$tmp/ticket.json" 2>"$tmp/err" || die "cannot read $id from the queue: $(head -n 1 "$tmp/err")" 8
jq -e --arg id "$id" 'type == "object" and .id == $id and (.title | type == "string") and (.labels | type == "array")' \
  "$tmp/ticket.json" >/dev/null 2>&1 || die "the queue answered something that is not $id" 8
has_label() { jq -e --arg l "$1" '.labels | map(tostring) | index($l) != null' "$tmp/ticket.json" >/dev/null; }
has_label needs-research || has_label needs-intel || die "$id has no needs-research label" 10
! has_label human || die "$id is labelled human" 10
project="$(jq -r '.project // ""' "$tmp/ticket.json")"
grep -v '^#' "$root/ops/projects.tsv" 2>/dev/null | awk -F'\t' -v p="$project" 'p != "" && tolower($1) == tolower(p) { f = 1 } END { exit !f }' \
  || die "$id's project is not in ops/projects.tsv: ${project:-none}" 10
bash "$q" trail "$id" > "$tmp/trail.json" 2>/dev/null && jq -e 'type == "array"' "$tmp/trail.json" >/dev/null 2>&1 \
  || die "cannot read $id's trail" 8

printf 'PROJECT=%s\nBRIEF:\n' "$project"
FACTORY_ROOT="$root" bash "$here/../../breach/scripts/brief.sh" --role research "$tmp/ticket.json" --trail "$tmp/trail.json"
