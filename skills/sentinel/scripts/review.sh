#!/usr/bin/env bash
# Sentinel's only way to post a verdict (SLTY-179): one pull request review, posted as the Sentinel GitHub App
# (scripts/app-token.sh sentinel), never the Commander's gh login. In strict mode the merge gate counts only reviews
# by that App's id (ops/identities.tsv), so a verdict posted any other way approves nothing.
# Usage: review.sh <owner/repo> <pr-number> <head-sha> < body
#   body      stdin. Line 1 must be the round line the gate reads: "[Sentinel] Round <1-3>/3 · <APPROVE|CHANGES|ESCALATE>".
#   head-sha  the full commit Sentinel reviewed (gh pr view <n> --json headRefOid, read BEFORE the diff). The review is
#             filed on that commit, so a push that lands during the review leaves the verdict stale; it can never sit
#             on code Sentinel did not read.
# Always a comment review (event COMMENT): the round line is the verdict, as the gate reads it.
# Prints the review's URL. The token is never printed and never an argument of any process; gh gets it in a clean
# environment (no caller variable, exported function, proxy or gh config can redirect the post).
# Exit: 2 bad input or a start-up variable set · 3 kill switch on · 8 Sentinel token missing · otherwise gh's exit code
# Run it as agents do, `bash <this file>` with Homebrew's bash first on PATH: the token script refuses a caller whose
# environment it cannot read, and on macOS that includes /bin/bash (exit 8, nothing posted).
# Start-up variables from the environment run caller code here (BASH_ENV, ENV) or trace it (SHELLOPTS, BASHOPTS, PS4);
# as in breach-pr.sh this only stops the script, and the token script's own check of its caller is the real control.
for v in BASH_ENV ENV SHELLOPTS BASHOPTS PS4; do
  [[ ! "$(declare -p "$v" 2>/dev/null)" =~ ^declare\ -[a-zA-Z-]*x ]] || { echo "$v is set: refusing to post a review" >&2; exit 2; }
done
set -euo pipefail
# This script's own names are never exported, whatever the caller exported: the token stays in this shell's memory
# and the final environment below holds five names only.
declare +x v f repo pr sha body round_re root token ghome gpath 2>/dev/null || true

usage() { echo "usage: review.sh <owner/repo> <pr-number> <head-sha> < body   (line 1: [Sentinel] Round <1-3>/3 · <APPROVE|CHANGES|ESCALATE>)" >&2; exit 2; }
[ $# -eq 3 ] || usage
repo="$1"; pr="$2"; sha="$3"
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || usage
[[ "$pr" =~ ^[1-9][0-9]*$ ]] || usage
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || usage

# The same round line the merge gate matches (skills/dispatch/scripts/merge-gate.sh, check 2), and nothing after it on line 1.
body="$(cat)"
round_re='^\[Sentinel\] Round [1-3]/3 · (APPROVE|CHANGES|ESCALATE)$'
[[ "${body%%$'\n'*}" =~ $round_re ]] || { echo "review.sh: line 1 of the body is not a Sentinel round line" >&2; usage; }

# This checkout, from the script's own place (never the environment): the kill switch and the token script beside it.
root="$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd -P)"
FACTORY_ROOT="$root" bash "$root/skills/kill-switch/scripts/kill-switch.sh" check || exit 3

token="$(bash "$root/scripts/app-token.sh" sentinel "$repo")" || token=""
[[ -n "$token" ]] || { echo "Sentinel token missing: refusing to post a review" >&2; exit 8; }

# gh's whole world: a private empty folder for its config and state, removed afterwards.
ghome="$(mktemp -d)"; trap 'rm -rf "$ghome"' EXIT
jq -cn --arg sha "$sha" --arg body "$body" '{commit_id: $sha, event: "COMMENT", body: $body}' | (
  # Clear every exported variable and every function with builtins only, then export exactly five names. `export` is
  # a builtin, so the token goes from this shell's memory into gh's environment and is never an argument.
  # gh is found on a fixed PATH unless FACTORY_TESTING=1 (tests need their stub), as in scripts/app-token.sh.
  gpath=/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin; [[ "${FACTORY_TESTING:-}" != 1 ]] || gpath="$PATH"
  for f in $(compgen -A function); do unset -f "$f"; done
  for v in $(compgen -e); do unset "$v" 2>/dev/null || true; done
  [ -z "$(compgen -e)" ] || { echo "review.sh: could not clear the environment" >&2; exit 2; }
  export PATH="$gpath" HOME="$ghome" GH_CONFIG_DIR="$ghome" GH_PROMPT_DISABLED=1 GH_TOKEN="$token"
  exec gh api --hostname github.com --method POST "repos/$repo/pulls/$pr/reviews" --input - --jq .html_url
)
