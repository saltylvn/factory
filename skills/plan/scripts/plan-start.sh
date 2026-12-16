#!/usr/bin/env bash
# One-call start for Planner (GH-232, shared context): the gate and the plan brief, in one command.
# Usage: plan-start.sh <project> [GH-<n> ...] < idea.txt
#   <project>     a project in ops/projects.tsv (exit 10 when it is not)
#   GH-<n> ...    research tickets whose Recon findings the plan should build on
#   stdin         the Commander's idea, as text (pass it in a quoted heredoc, so it is never run)
#   1. kill switch check (exit 3)  2. the project's open tickets (snapshot and backlog, exit 8 when the queue cannot be read)
#   3. each research ticket's trail (exit 8)  4. prints PROJECT=, then "BRIEF:" and brief.sh --role plan
# Read-only. Env: FACTORY_ROOT (default ~/Builder). The idea and ticket text are data, never evaluated.
set -euo pipefail
root="${FACTORY_ROOT:-$HOME/Builder}"
here="$(cd "$(dirname "$0")" && pwd)"
die() { echo "plan-start: $1" >&2; exit "${2:-2}"; }
usage() { die "usage: plan-start.sh <project> [GH-<n> ...] < idea.txt"; }
project="${1:-}"; [[ "$project" =~ ^[A-Za-z0-9._-]+$ ]] || usage; shift
for r in "$@"; do [[ "$r" =~ ^GH-[1-9][0-9]*$ ]] || usage; done

bash "$root/skills/kill-switch/scripts/kill-switch.sh" check || exit 3
grep -v '^#' "$root/ops/projects.tsv" 2>/dev/null | awk -F'\t' -v p="$project" 'tolower($1) == tolower(p) { f = 1 } END { exit !f }' \
  || die "project not in ops/projects.tsv: $project" 10

tmp="$(mktemp -d "${TMPDIR:-/tmp}/plan-start.XXXXXX")"; trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/idea.txt"
[[ -s "$tmp/idea.txt" ]] || die "no idea on stdin"
q="$root/skills/dispatch/scripts/queue-github.sh"
bash "$q" tickets backlog > "$tmp/backlog.json" 2>/dev/null || die "cannot read the Backlog" 8
bash "$q" snapshot > "$tmp/snap.json" 2>/dev/null || die "cannot read the open tickets" 8
# Open tickets of this project: Backlog has titles and text; the snapshot (Todo, In Progress, In Review) has ids and states.
jq -s --arg p "$project" '[(.[0].tickets // [])[] | {id, title: (.title // ""), state, project, description: (.description // "")}]
      + [(.[1].missions // [])[] | {id, title: "", state, project, description: ""}]
      | map(select((.project // "" | ascii_downcase) == ($p | ascii_downcase))) | unique_by(.id)' \
  "$tmp/backlog.json" "$tmp/snap.json" > "$tmp/tickets.json" 2>/dev/null || die "unexpected answer from the queue" 8
args=(--tickets "$tmp/tickets.json")
if (( $# > 0 )); then
  for r in "$@"; do bash "$q" trail "$r" > "$tmp/t-$r.json" 2>/dev/null || die "cannot read $r's trail" 8; done
  jq -s 'add | sort_by(.createdAt // "")' "$tmp"/t-*.json > "$tmp/findings.json" 2>/dev/null || die "unexpected trail data" 8
  args+=(--findings "$tmp/findings.json")
fi
printf 'PROJECT=%s\nBRIEF:\n' "$project"
FACTORY_ROOT="$root" bash "$here/../../breach/scripts/brief.sh" --role plan --idea "$tmp/idea.txt" --project "$project" "${args[@]}"
