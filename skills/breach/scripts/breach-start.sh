#!/usr/bin/env bash
# One-call start for Breacher (GH-229, shared context): the gates, prepare or resume, and the brief, in one command.
# Usage: breach-start.sh GH-<n> [--fix <branch>]
#   1. kill switch check            (exit 3 when on)
#   2. the ticket from the queue     (queue-github.sh show; exit 8 when the queue cannot be read)
#   3. ticket gate                   build: Todo or In Progress; --fix: In Review. agent-ok, not human, project in
#                                    ops/projects.tsv (exit 10, the reason on stderr, nothing changed)
#   4. mode fact                     MODE=guarded|express|unknown from logs/dispatch-settings (the Express rule in SKILL.md
#                                    decides what to do with it; unknown means treat as Express)
#   5. prepare, or resume            breach-prepare.sh <project> <branch>; --reenter when the branch already exists
#                                    (an interrupted build, or --fix). Its exit codes pass through unchanged (2, 4, 5, 6, 7).
#   6. open PRs on the repo          best effort, for the brief's collision warning (gh pr list; skipped on any failure)
#      --fix: the branch's PR reviews  best effort, so the brief carries Sentinel's latest findings (GH-231)
#   7. prints prepare's KEY=value facts, BRANCH=, RESUMED=0|1, MODE=, then a line "BRIEF:" and brief.sh's output
# Why: about six orientation round trips become one, and the gates run in code a model cannot skip.
# Env: FACTORY_ROOT (default ~/Builder). Ticket text is data: read with jq, passed to brief.sh as a file, never evaluated.
set -euo pipefail
root="${FACTORY_ROOT:-$HOME/Builder}"
die() { echo "breach-start: $1" >&2; exit "${2:-2}"; }
id="${1:-}"; mode=build; fix_branch=""
[[ "$id" =~ ^GH-[1-9][0-9]*$ ]] || die "usage: breach-start.sh GH-<n> [--fix <branch>]"
if (( $# == 3 )) && [[ "$2" == --fix ]]; then mode=fix; fix_branch="$3"
elif (( $# != 1 )); then die "usage: breach-start.sh GH-<n> [--fix <branch>]"; fi

bash "$root/skills/kill-switch/scripts/kill-switch.sh" check || exit 3

tmp="$(mktemp -d "${TMPDIR:-/tmp}/breach-start.XXXXXX")"; trap 'rm -rf "$tmp"' EXIT
bash "$root/skills/dispatch/scripts/queue-github.sh" show "$id" > "$tmp/ticket.json" 2>"$tmp/err" \
  || die "cannot read $id from the queue: $(head -n 1 "$tmp/err")" 8
jq -e --arg id "$id" 'type == "object" and .id == $id and (.title | type == "string") and (.labels | type == "array")' \
  "$tmp/ticket.json" >/dev/null 2>&1 || die "the queue answered something that is not $id" 8

state="$(jq -r '.state // ""' "$tmp/ticket.json")"
project="$(jq -r '.project // ""' "$tmp/ticket.json")"
has_label() { jq -e --arg l "$1" '.labels | map(tostring) | index($l) != null' "$tmp/ticket.json" >/dev/null; }
if [[ "$mode" == fix ]]; then
  [[ "$state" == "In Review" ]] || die "$id is $state, not In Review: a fix run needs its open PR" 10
else
  [[ "$state" == Todo || "$state" == "In Progress" ]] || die "$id is $state, not Todo: it is not approved" 10
fi
has_label agent-ok || die "$id has no agent-ok label" 10
! has_label human || die "$id is labelled human" 10
row="$(grep -v '^#' "$root/ops/projects.tsv" 2>/dev/null | awk -F'\t' -v p="$project" 'p != "" && tolower($1) == tolower(p)' | head -n 1)"
[[ -n "$row" ]] || die "$id's project is not in ops/projects.tsv: ${project:-none}" 10
IFS=$'\t' read -r _ github local_path _ <<<"$row"

# The mode as a fact, from the file dispatch rewrites every run (never from the ticket or the caller).
settings="$root/logs/dispatch-settings"; run_mode=unknown
if [[ -r "$settings" ]] && ! grep -qx 'REPOS=none' "$settings"; then
  m="$(grep -E '^MODE=(guarded|express)$' "$settings" | head -n 1 | cut -d= -f2 || true)"
  r="$(awk -v g="$github" '$1 == "REPO" && $2 == g { print $3; exit }' "$settings")"
  if [[ "$m" == express || "$r" == express || "$r" == prototype ]]; then run_mode=express
  elif [[ "$m" == guarded && -n "$r" ]]; then run_mode=guarded; fi
fi

if [[ "$mode" == fix ]]; then branch="$fix_branch"
else
  n="${id#GH-}"
  slug="$(jq -r '.title' "$tmp/ticket.json" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+//' | cut -c1-40 | sed -E 's/-+$//')"
  branch="saltylvn/gh-$n-${slug:-ticket}"
fi
repo="$root/$local_path"; [[ "$local_path" == "." ]] && repo="$root"
resumed=0; args=("$project" "$branch")
if [[ "$mode" == fix ]] || git -C "$repo" show-ref --verify --quiet "refs/heads/$branch" 2>/dev/null; then resumed=1; args+=(--reenter); fi
set +e; bash "$root/skills/breach/scripts/breach-prepare.sh" "${args[@]}" > "$tmp/facts"; rc=$?; set -e
(( rc == 0 )) || exit "$rc"
printf 'BRANCH=%s\n' "$branch" >> "$tmp/facts"

prs=()
if command -v gh >/dev/null 2>&1; then
  t=(); if command -v timeout >/dev/null 2>&1; then t=(timeout 20); fi   # many Macs have no timeout: then gh's own limits apply
  if ${t[@]+"${t[@]}"} gh pr list --repo "$github" --state open --limit 50 --json number,title,files \
       --jq 'map({number, title, files: [.files[].path]})' > "$tmp/prs.json" 2>/dev/null \
     && jq -e 'type == "array"' "$tmp/prs.json" >/dev/null 2>&1; then prs=(--open-prs "$tmp/prs.json"); fi
  if [[ "$mode" == fix ]]; then
    num="$(${t[@]+"${t[@]}"} gh pr list --repo "$github" --state open --head "$branch" --json number 2>/dev/null | jq -r '.[0].number // empty' 2>/dev/null || true)"
    if [[ "$num" =~ ^[0-9]+$ ]] && ${t[@]+"${t[@]}"} gh pr view "$num" --repo "$github" --json reviews 2>/dev/null \
         | jq -e '[.reviews[] | {body: (.body // ""), createdAt: (.submittedAt // "")}]' > "$tmp/reviews.json" 2>/dev/null; then
      prs+=(--reviews "$tmp/reviews.json")
    fi
  fi
fi

cat "$tmp/facts"
printf 'RESUMED=%s\nMODE=%s\nBRIEF:\n' "$resumed" "$run_mode"
FACTORY_ROOT="${BRIEF_ROOT:-$(grep -E '^WORKTREE=' "$tmp/facts" | head -n 1 | cut -d= -f2-)}" \
  bash "$(dirname "$0")/brief.sh" --role build "$tmp/ticket.json" --facts "$tmp/facts" ${prs[@]+"${prs[@]}"}
