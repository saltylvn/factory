#!/usr/bin/env bash
# factory-attest (OPS-183 part 1): re-reads GitHub's own record of who authored, reviewed and merged, so the
# check runs on GitHub's servers and does not trust the agents' machine. Read-only: it only calls `gh api` GETs.
# Usage: attest.sh pr   <owner/repo> <pr-number>   PR events: author, Sentinel verdict, commit authorship
#        attest.sh push <owner/repo> <sha>         push to main: the commit came from a PR merged by the right actor
# Exit: 0 attested · 1 attestation failed (every reason printed as "attest: FAIL <reason>") · 2 bad usage · 3 GitHub lookup failed
# The run is red whenever it exits non-zero; merge-gate (part 2) reads the check run `factory-attest`, conclusion success.
# A PR with no Sentinel APPROVE yet prints "attest: FAIL pending: ..." and exits 1: not a crash, and a later
# pull_request_review event runs the job again on the same head.
set -uo pipefail
start=$SECONDS
here="$(cd "$(dirname "$0")" && pwd)"

# ---- Constants. TODO(ids PR): ops/identities.tsv does not hold these ids yet; once it does, identity.sh wins and
# this block is only a fallback. These are the only places the ids live in this script. Ids are public numbers, not secrets.
FALLBACK_BREACHER_ID=366234702   # factory-builder-agent (Breacher App bot)
FALLBACK_SENTINEL_ID=367144694   # factory-sentinel-agent (Sentinel App bot)
FALLBACK_MERGER_ID=367145658     # factory-merger-agent (Merger App bot)
COMMANDER_LOGIN=saltylvn         # merged_by.login of a Commander merge
# Commits committed at or after this UTC time must be authored by the Breacher App (OPS-167). 9999 = not cut over
# yet (same convention as the Overwatch cutover in identities.tsv); the cutover PR sets the real time.
AGENT_AUTHOR_SINCE="${AGENT_AUTHOR_SINCE:-9999-12-31T00:00:00Z}"
# Sentinel's review contract: first line "[Sentinel] Round <r>/3 · APPROVE", plus one confidence line with the five
# merge-confidence parts, each 1-3 (the scale decision.sh validates): "Confidence: risk=3 performance=3 ...".
CONF_RE='(^|\n)Confidence: risk=[1-3] performance=[1-3] security=[1-3] correctness=[1-3] reversibility=[1-3][ \t\r]*(\n|$)'
APPROVE_RE='\A\[Sentinel\] Round [1-3]/3 · APPROVE[ \t\r]*(\n|\z)'
# ----

id_of() { # <role> <fallback>: the registry's github_user_id, else the fallback
  local v; v="$(bash "$here/identity.sh" get "$1" github_user_id 2>/dev/null)" || v="-"
  if [[ "$v" =~ ^[0-9]+$ ]]; then echo "$v"; else echo "$2"; fi
}
BREACHER_ID="$(id_of breacher "$FALLBACK_BREACHER_ID")"
SENTINEL_ID="$(id_of sentinel "$FALLBACK_SENTINEL_ID")"
MERGER_ID="$(id_of merger "$FALLBACK_MERGER_ID")"

fails=()
fail() { fails+=("$1"); }
api() { # <path>: JSON; paginated arrays are joined. Exits 3 with a clear message when GitHub fails.
  local out
  out="$(gh api --paginate "$1" 2>&1)" || { echo "attest: lookup failed: gh api $1: $(head -c 200 <<<"$out")" >&2; exit 3; }
  jq -s 'if length == 1 then .[0] else add end' <<<"$out" 2>/dev/null || { echo "attest: lookup failed: gh api $1 returned non-JSON" >&2; exit 3; }
}
finish() { # <what>
  local rt=$((SECONDS - start)) f
  for f in "${fails[@]+"${fails[@]}"}"; do echo "attest: FAIL $f"; done
  echo "attest: runtime=${rt}s (Actions minutes are billed per job, rounded up)"
  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    { echo "### factory-attest: $([[ ${#fails[@]} -eq 0 ]] && echo PASS || echo FAIL)"
      for f in "${fails[@]+"${fails[@]}"}"; do echo "- $f"; done
      echo "runtime: ${rt}s"; } >> "$GITHUB_STEP_SUMMARY"
  fi
  [[ ${#fails[@]} -eq 0 ]] || exit 1
  echo "attest: PASS $1"; exit 0
}

attest_pr() { # <repo> <n>
  local repo="$1" n="$2" pr reviews commits head forged latest bad
  pr="$(api "repos/$repo/pulls/$n")" || exit $?
  reviews="$(api "repos/$repo/pulls/$n/reviews")" || exit $?
  commits="$(api "repos/$repo/pulls/$n/commits")" || exit $?
  head="$(jq -r '.head.sha // ""' <<<"$pr")"
  [[ "$head" =~ ^[0-9a-f]{40}$ ]] || { echo "attest: lookup failed: PR #$n has no head sha" >&2; exit 3; }

  [[ "$(jq -r '.user.id // 0' <<<"$pr")" == "$BREACHER_ID" ]] \
    || fail "author: PR #$n is by $(jq -r '.user.login // "unknown"' <<<"$pr"), not the Breacher App (id $BREACHER_ID)"

  # Any [Sentinel] review from someone other than the Sentinel App is a forgery, on any commit.
  forged="$(jq -r --argjson s "$SENTINEL_ID" '[.[] | select((.body // "") | test("\\A\\s*\\[Sentinel\\]")) | select((.user.id // 0) != $s) | .user.login // "unknown"] | unique | join(", ")' <<<"$reviews")"
  [[ -z "$forged" ]] || fail "forged: [Sentinel] review by $forged, not the Sentinel App (id $SENTINEL_ID)"

  latest="$(jq -c --arg h "$head" '[.[] | select(.commit_id == $h and ((.body // "") | test("\\A\\[Sentinel\\] Round")))] | last // empty' <<<"$reviews")"
  if [[ -z "$latest" ]]; then
    fail "pending: no [Sentinel] Round review on head ${head:0:12} yet; the job runs again when Sentinel reviews"
  else
    [[ "$(jq -r '.user.id // 0' <<<"$latest")" == "$SENTINEL_ID" ]] \
      || fail "reviewer: latest [Sentinel] Round review on head is by $(jq -r '.user.login // "unknown"' <<<"$latest"), not the Sentinel App"
    jq -e --arg re "$APPROVE_RE" '.body | test($re)' <<<"$latest" >/dev/null \
      || fail "verdict: latest [Sentinel] Round review on head is not APPROVE"
    jq -e --arg re "$CONF_RE" '.body | test($re)' <<<"$latest" >/dev/null \
      || fail "confidence: latest [Sentinel] review has no valid 'Confidence: risk=N performance=N security=N correctness=N reversibility=N' line (N 1-3)"
  fi

  bad="$(jq -r --arg since "$AGENT_AUTHOR_SINCE" --argjson b "$BREACHER_ID" \
    '[.[] | select((.commit.committer.date // "") >= $since) | select((.author.id // 0) != $b) | "\(.sha[0:12]) by \(.author.login // .commit.author.name // "unknown")"] | join(", ")' <<<"$commits")"
  [[ -z "$bad" ]] || fail "commits: committed after $AGENT_AUTHOR_SINCE but not authored by the Breacher App: $bad"
  finish "PR #$n head ${head:0:12}"
}

attest_push() { # <repo> <sha>
  local repo="$1" sha="$2" prs commit n pr by key
  commit="$(api "repos/$repo/commits/$sha")" || exit $?
  prs="$(api "repos/$repo/commits/$sha/pulls")" || exit $?
  n="$(jq -r --arg sha "$sha" '[.[] | select(.merged_at != null and .base.ref == "main" and .merge_commit_sha == $sha)] | first | .number // empty' <<<"$prs")"
  if [[ -z "$n" ]]; then fail "direct-push: commit ${sha:0:12} does not belong to a merged PR into main"; finish "push ${sha:0:12}"; fi
  pr="$(api "repos/$repo/pulls/$n")" || exit $?
  by="$(jq -r '.merged_by.login // "unknown"' <<<"$pr")"
  if [[ "$(jq -r '.merged_by.id // 0' <<<"$pr")" == "$MERGER_ID" ]]; then
    # The merge commit message must name this merge's decision key: merge:<repo>#<pr>:<head sha> (decision.sh).
    key="merge:$repo#$n:$(jq -r '.head.sha // ""' <<<"$pr")"
    jq -e --arg k "$key" '.commit.message | contains($k)' <<<"$commit" >/dev/null \
      || fail "decision-key: PR #$n merged by the Merger App but the merge commit does not name '$key'"
  elif [[ "$(jq -r '.merged_by.login // ""' <<<"$pr")" != "$COMMANDER_LOGIN" ]]; then
    fail "merger: PR #$n was merged by $by; only the Merger App (with a decision key) or the Commander may merge"
  fi
  finish "push ${sha:0:12} (PR #$n merged by $by)"
}

[[ $# -eq 3 && "$2" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || { echo "usage: attest.sh pr|push <owner/repo> <pr-number|sha>" >&2; exit 2; }
case "$1" in
  pr)   [[ "$3" =~ ^[0-9]+$ ]] || { echo "attest: bad PR number" >&2; exit 2; }; attest_pr "$2" "$3" ;;
  push) [[ "$3" =~ ^[0-9a-f]{40}$ ]] || { echo "attest: bad sha" >&2; exit 2; }; attest_push "$2" "$3" ;;
  *)    echo "usage: attest.sh pr|push <owner/repo> <pr-number|sha>" >&2; exit 2 ;;
esac
