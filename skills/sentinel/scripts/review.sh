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
# Nothing but gh is looked up on PATH: the script uses builtins, and runs its two helper scripts under this same bash
# ($BASH), and only when that names a bash at one of four fixed paths: bash works out $BASH from how it was started,
# so a caller could otherwise make it name a wrapper. A shim mktemp, jq, cat or bash on the caller's PATH therefore
# has nothing to intercept. Not covered here: a program replaced inside a fixed folder this user can write
# (/opt/homebrew/bin). That is the same-user limit of every App token on this Mac (issues #124 and #126).
# Exit: 2 bad input, a start-up variable set or an unknown bash · 3 kill switch on · 8 Sentinel token missing (or no safe folder for gh) · otherwise gh's exit code
# Run it as agents do, `bash <this file>` with Homebrew's bash first on PATH: the token script refuses a caller whose
# environment it cannot read, and on macOS that includes /bin/bash (exit 8, nothing posted).
# Start-up variables from the environment run caller code here (BASH_ENV, ENV) or trace it (SHELLOPTS, BASHOPTS, PS4);
# as in breach-pr.sh this only stops the script, and the token script's own check of its caller is the real control.
for v in BASH_ENV ENV SHELLOPTS BASHOPTS PS4; do
  [[ ! "$(declare -p "$v" 2>/dev/null)" =~ ^declare\ -[a-zA-Z-]*x ]] || { echo "$v is set: refusing to post a review" >&2; exit 2; }
done
set -euo pipefail
case "$BASH" in /opt/homebrew/bin/bash|/usr/local/bin/bash|/usr/bin/bash|/bin/bash) ;;
  *) echo "review.sh: the shell reports itself as '$BASH', not a known bash: refusing to post a review" >&2; exit 2 ;; esac
# This script's own names are never exported, whatever the caller exported: the token stays in this shell's memory
# and the final environment below holds five names only.
declare +x v f repo pr sha body round_re src dir root token gdir gpath 2>/dev/null || true

usage() { echo "usage: review.sh <owner/repo> <pr-number> <head-sha> < body   (line 1: [Sentinel] Round <1-3>/3 · <APPROVE|CHANGES|ESCALATE>)" >&2; exit 2; }
[ $# -eq 3 ] || usage
repo="$1"; pr="$2"; sha="$3"
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || usage
case "${repo%%/*}" in .|..) usage ;; esac; case "${repo#*/}" in .|..) usage ;; esac   # never a path step in the API URL
[[ "$pr" =~ ^[1-9][0-9]*$ ]] || usage
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || usage

# The same round line the merge gate matches (skills/dispatch/scripts/merge-gate.sh, check 2), and nothing after it on line 1.
IFS= read -r -d '' body || true                                   # all of stdin, with a builtin
while [[ "$body" == *$'\n' ]]; do body="${body%$'\n'}"; done       # trailing blank lines dropped
round_re='^\[Sentinel\] Round [1-3]/3 · (APPROVE|CHANGES|ESCALATE)$'
[[ "${body%%$'\n'*}" =~ $round_re ]] || { echo "review.sh: line 1 of the body is not a Sentinel round line" >&2; usage; }

# This checkout, from the script's own place (never the environment): the kill switch and the token script beside it.
src="${BASH_SOURCE[0]}"; dir="${src%/*}"; [[ "$dir" != "$src" ]] || dir=.
root="$(cd -P -- "$dir/../../.." && pwd -P)"
FACTORY_ROOT="$root" "$BASH" "$root/skills/kill-switch/scripts/kill-switch.sh" check || exit 3

token="$("$BASH" "$root/scripts/app-token.sh" sentinel "$repo")" || token=""
[[ -n "$token" ]] || { echo "Sentinel token missing: refusing to post a review" >&2; exit 8; }

# gh's config folder and home: a fixed, root-owned, empty folder that nothing running as this user can write. No
# temporary folder to create or race for, so nobody can plant a gh config (http_unix_socket, api_host) in front of the token.
gdir=/var/empty
[[ ! -w "$gdir" && ! -w /var ]] || { echo "review.sh: $gdir is writable by this user: refusing to post a review" >&2; exit 8; }
printf '%s' "$body" | (
  # Clear every exported variable and every function with builtins only, then export exactly five names. `export` is
  # a builtin, so the token goes from this shell's memory into gh's environment and is never an argument.
  # gh is found on a fixed PATH unless FACTORY_TESTING=1 (tests need their stub), as in scripts/app-token.sh.
  gpath=/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin; [[ "${FACTORY_TESTING:-}" != 1 ]] || gpath="$PATH"
  for f in $(compgen -A function); do unset -f "$f"; done
  for v in $(compgen -e); do unset "$v" 2>/dev/null || true; done
  [ -z "$(compgen -e)" ] || { echo "review.sh: could not clear the environment" >&2; exit 2; }
  export PATH="$gpath" HOME="$gdir" GH_CONFIG_DIR="$gdir" GH_PROMPT_DISABLED=1 GH_TOKEN="$token"
  # gh builds the JSON: two plain fields, and the body read from stdin exactly as it is (never reinterpreted).
  exec gh api --hostname github.com --method POST "repos/$repo/pulls/$pr/reviews" -f "commit_id=$sha" -f event=COMMENT -F body=@- --jq .html_url
)
