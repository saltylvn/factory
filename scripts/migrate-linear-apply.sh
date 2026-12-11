#!/usr/bin/env bash
# Move the open Linear tickets to GitHub issues (phase 6, step 6). Usage:
#   migrate-linear-apply.sh <linear-export.csv> <ops/projects.tsv> [--skip IDS] [--backlog IDS]            dry run: prints counts, writes nothing
#   migrate-linear-apply.sh <linear-export.csv> <ops/projects.tsv> [--skip IDS] [--backlog IDS] --apply    creates the issues and blocker links
# --skip leaves tickets out; --backlog creates them in state:backlog (see scripts/migrate-linear-csv.py).
# The plan comes from scripts/migrate-linear-csv.py (read its header for what a ticket becomes). Every write goes through
# skills/dispatch/scripts/queue-github-write.sh, the only holder of the Dispatcher App's token: this script has no
# credentials, no gh calls and no network of its own.
# Idempotent: `create` answers the existing GH-<n> for a key it has seen (a hidden marker in the issue body, closed issues
# included) and `block` answers "exists" for a link already there, so a run that stopped halfway is simply run again.
# stdout: nothing until every issue and link is in place, then one line per ticket: <linear id><TAB>GH-<n>. Keep that map.
# Exit: 0 ok, 1 the plan has problems (nothing was called), 2 usage, 8 the writer failed or answered something unexpected.
# One-time tool: the Linear removal PR deletes it. Tests: tests/migrate-linear-apply.test.sh (the writer is a stub).
set -euo pipefail
usage() { echo "usage: migrate-linear-apply.sh <linear-export.csv> <ops/projects.tsv> [--skip IDS] [--backlog IDS] [--apply]" >&2; exit 2; }
[ $# -ge 2 ] || usage
csv="$1"; reg="$2"; shift 2
apply=0; skip=""; backlog=""
while [ $# -gt 0 ]; do
  case "$1" in
    --apply) apply=1; shift ;;
    --skip)  [ $# -ge 2 ] || usage; skip="$2"; shift 2 ;;
    --backlog) [ $# -ge 2 ] || usage; backlog="$2"; shift 2 ;;
    *) usage ;;
  esac
done

# This checkout, from the script's own place (never the environment).
src="${BASH_SOURCE[0]}"; dir="${src%/*}"; [ "$dir" != "$src" ] || dir=.
root="$(cd -P -- "$dir/.." && pwd -P)"
writer="$root/skills/dispatch/scripts/queue-github-write.sh"
[ "${FACTORY_TESTING:-}" != 1 ] || writer="${QUEUE_WRITER:-$writer}"   # tests only: a stub writer

args=(plan "$csv" "$reg"); [ -z "$skip" ] || args+=(--skip "$skip"); [ -z "$backlog" ] || args+=(--backlog "$backlog")
plan="$(python3 -I "$root/scripts/migrate-linear-csv.py" "${args[@]}")" || exit $?   # 1 = problems, 2 = usage; nothing printed
n="$(jq 'length' <<<"$plan")" || exit 8
links="$(jq '[.[].blocked_by | length] | add // 0' <<<"$plan")" || exit 8

if [ "$apply" -ne 1 ]; then
  echo "dry run: $n issues, $links blocker links; nothing was written"
  exit 0
fi
[ "$n" -gt 0 ] || { echo "migrate-linear-apply: the plan is empty" >&2; exit 8; }

"$BASH" "$writer" setup >/dev/null || exit 8   # the labels and the registry's project labels exist before any issue uses them

id_re='^GH-[1-9][0-9]*$'
map=""
rows="$(jq -c '.[]' <<<"$plan")" || exit 8
while IFS= read -r item; do
  [ -n "$item" ] || continue
  lid="$(jq -r '.linear_id' <<<"$item")" || exit 8
  key="$(jq -r '.key' <<<"$item")" || exit 8
  payload="$(jq -c '{title, body, labels} + (if .milestone then {milestone} else {} end)' <<<"$item")" || exit 8
  gid="$(printf '%s' "$payload" | "$BASH" "$writer" create "$key")" || exit 8
  [[ "$gid" =~ $id_re ]] || { echo "migrate-linear-apply: the writer answered a bad id for $lid" >&2; exit 8; }
  map+="$lid"$'\t'"$gid"$'\n'
done <<<"$rows"

idmap="$(printf '%s' "$map" | jq -Rn '[inputs | split("\t") | {(.[0]): .[1]}] | add')" || exit 8
pairs="$(jq -r --argjson m "$idmap" '.[] | .linear_id as $a | .blocked_by[] | "\($m[$a]) \($m[.])"' <<<"$plan")" || exit 8
while read -r a b; do
  [ -n "$a" ] || continue
  [[ "$a" =~ $id_re && "$b" =~ $id_re ]] || { echo "migrate-linear-apply: a blocker has no issue number" >&2; exit 8; }
  "$BASH" "$writer" block "$a" "$b" >/dev/null || exit 8
done <<<"$pairs"

printf '%s' "$map"
