#!/usr/bin/env bash
# Actor verifier (OPS-182 part 1, design 3.5 of Separation of duties): checks that every signed claim a gate
# relies on was made by the actor id of the role that owns it, per ops/identities.tsv, read only through scripts/identity.sh.
# Usage: verify-actors.sh < input.json          (IDENTITY_MODE=legacy|strict, default and unknown = strict: fail closed)
# Input: {"ticket":"OPS-N",
#         "comments":[{"body":"<first line>","userId":str|null,"botActorId":str|null,"createdAt":"<UTC ISO>"}],   Linear comments
#         "history": [{"fromState":str,"toState":str,"userId":str|null,"botActorId":str|null,"createdAt":"<UTC ISO>"}],   Linear moves
#         "github":  [{"kind":"review"|"merge","body":str?,"login":str,"id":number|null,"createdAt":"<UTC ISO>"?}]}   reviews, merges
#   comments/history/github may be absent. Only these are claims; everything else is ignored:
#   [Sentinel] Round -> sentinel-round (also a GitHub review) · [Sentinel] Readiness check -> sentinel-readiness
#   [Planner] -> planner-readiness · [Commander] Human approval -> commander-approval · Backlog->Todo -> todo-move (Commander)
#   [Overwatch] Decision -> overwatch-decision (the role "Overwatch" resolves to at createdAt) · GitHub merge -> merge (merger)
#   The actor of a Linear item is botActorId, else userId; of a GitHub item its id (the login only when id is null).
# Output, one line per claim, in input order: IDENTITY=ok|warn|mismatch CLAIM=<slug> TICKET=<id>
#   Not the expected role, an empty "-" registry id, or an unresolvable actor is a mismatch. legacy prints warn for it; strict prints mismatch.
# Exit: 0 all claims ok (or warn) · 1 at least one mismatch · 2 malformed input or usage · 3 registry missing or invalid (no output)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
idsh="$here/identity.sh"
command -v jq >/dev/null 2>&1 || { echo "verify-actors: jq is required" >&2; exit 2; }
[[ $# -eq 0 ]] || { echo "usage: verify-actors.sh < input.json" >&2; exit 2; }

input="$(cat)"
[[ -n "$input" ]] || { echo "verify-actors: empty input" >&2; exit 2; }

# Validate the whole document before reading any claim out of it.
valid='
  def sopt: . == null or type == "string";
  def iso: type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$");
  def arr(f): . == null or (type == "array" and all(.[]; type == "object" and f));
  type == "object"
  and (.ticket | type == "string" and test("^[A-Za-z]+-[0-9]+$"))
  and (.comments | arr((.body | type == "string") and (.userId | sopt) and (.botActorId | sopt) and (.createdAt | iso)))
  and (.history  | arr((.fromState | type == "string") and (.toState | type == "string") and (.userId | sopt) and (.botActorId | sopt) and (.createdAt | iso)))
  and (.github   | arr((.kind == "review" or .kind == "merge") and (.login | type == "string") and (.id == null or (.id | type == "number")) and (.body | sopt) and (.createdAt | sopt)))'
printf '%s' "$input" | jq -e "$valid" >/dev/null 2>&1 || { echo "verify-actors: malformed input" >&2; exit 2; }

# A broken registry stops everything before any verdict is printed.
rc=0; bash "$idsh" validate >/dev/null 2>&1 || rc=$?
[[ $rc -eq 0 ]] || { echo "verify-actors: registry missing or invalid (identity.sh exit $rc)" >&2; exit 3; }

mode="${IDENTITY_MODE:-strict}"
[[ "$mode" == legacy ]] || mode=strict

# claims: slug, system (linear|github), actor id ("-" when empty), createdAt ("-" when absent), one tab-separated row each.
claims="$(printf '%s' "$input" | jq -r '
  def clean: if type == "string" and . != "" and (test("[[:space:]]") | not) then . else "-" end;
  def first: split("\n")[0];
  def linear_actor: (if (.botActorId // "") != "" then .botActorId else (.userId // "") end) | clean;
  def slug_of_body: first as $l
    | if ($l | startswith("[Sentinel] Round")) then "sentinel-round"
      elif ($l | startswith("[Sentinel] Readiness check")) then "sentinel-readiness"
      elif ($l | startswith("[Planner]")) then "planner-readiness"
      elif ($l | startswith("[Commander] Human approval")) then "commander-approval"
      elif ($l | startswith("[Overwatch] Decision")) then "overwatch-decision"
      else empty end;
  ((.comments // [])[] | (.body | slug_of_body) as $s | [$s, "linear", linear_actor, .createdAt]),
  ((.history // [])[] | select(.fromState == "Backlog" and .toState == "Todo") | ["todo-move", "linear", linear_actor, .createdAt]),
  ((.github // [])[]
    | (.id | if . == null then null else tostring end) as $gid
    | (if $gid != null then $gid else .login end | clean) as $a
    | if .kind == "merge" then ["merge", "github", $a, (.createdAt // "-")]
      elif ((.body // "") | first | startswith("[Sentinel] Round")) then ["sentinel-round", "github", $a, (.createdAt // "-")]
      else empty end)
  | @tsv')"
ticket="$(printf '%s' "$input" | jq -r '.ticket')"

expected_key() { # slug -> registry row key that owns the claim (overwatch-decision is time-dependent: handled in verify)
  case "$1" in
    sentinel-round|sentinel-readiness) echo sentinel ;;
    planner-readiness) echo planner ;;
    commander-approval|todo-move) echo commander ;;
    merge) echo merger ;;
    *) echo "" ;;
  esac
}

actor_key() { # system id -> row key of the registry row that owns the id, or empty; exit 3 if the registry breaks mid-run
  local sys="$1" id="$2" k r=0
  [[ "$id" != "-" ]] || return 0
  if [[ "$sys" == github ]]; then
    # A GitHub review or merge reports the actor's user id (a bot user id for an App). The App id column is a different
    # number space and is never matched here: an outside user whose id equals an App id must not pass as that role.
    k="$(bash "$idsh" role-of github "$id" 2>/dev/null)" || r=$?
  else
    k="$(bash "$idsh" role-of linear "$id" 2>/dev/null)" || r=$?
  fi
  [[ $r -ne 3 ]] || { echo "verify-actors: registry became invalid" >&2; exit 3; }
  [[ $r -ne 0 ]] || echo "$k"
}

verify() { # slug system id created -> 0 when the actor is the role that owns the claim
  local slug="$1" sys="$2" id="$3" at="$4" key want rid ids
  key="$(actor_key "$sys" "$id")" || exit 3
  [[ -n "$key" ]] || return 1
  if [[ "$slug" == overwatch-decision ]]; then
    [[ "$at" != "-" ]] || return 1
    ids="$(bash "$idsh" registry resolve Overwatch "$at" 2>/dev/null)" || return 1
    rid="$(bash "$idsh" registry get "$key" role_id 2>/dev/null)" || return 1
    grep -qxF "$rid" <<<"$ids"
  else
    want="$(expected_key "$slug")"
    [[ -n "$want" && "$key" == "$want" ]]
  fi
}

any_mismatch=0
while IFS=$'\t' read -r slug sys id at; do
  [[ -n "$slug" ]] || continue
  if verify "$slug" "$sys" "$id" "$at"; then verdict=ok
  elif [[ "$mode" == legacy ]]; then verdict=warn
  else verdict=mismatch; any_mismatch=1; fi
  echo "IDENTITY=$verdict CLAIM=$slug TICKET=$ticket"
done <<<"$claims"
[[ $any_mismatch -eq 0 ]] || exit 1
