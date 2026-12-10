#!/usr/bin/env bash
# Tests for scripts/attest.sh (OPS-183 part 1) with a stubbed gh serving fixture API JSON. No network.
# Usage: bash tests/attest.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/scripts"
cp "$here/scripts/attest.sh" "$here/scripts/identity.sh" "$tmp/scripts/"   # identity.sh finds no registry here: ids fall back
cat > "$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
# Stub: `gh api --paginate <path>` prints $FIX/<path with / as _>, or fails when GH_FAIL=1 or the fixture is missing.
[ "${GH_FAIL:-0}" = 1 ] && { echo "HTTP 502" >&2; exit 1; }
[ "$1 $2" = "api --paginate" ] || { echo "unexpected gh call: $*" >&2; exit 1; }
f="$FIX/$(printf '%s' "$3" | tr / _)"
[ -e "$f" ] || { echo "no fixture for $3" >&2; exit 1; }
cat "$f"
STUB
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" FIX="$tmp/fix"
unset GITHUB_STEP_SUMMARY

R=saltylvn/the-factory
H=1111111111111111111111111111111111111111; OLD=2222222222222222222222222222222222222222; M=3333333333333333333333333333333333333333
BR=366234702; SE=367144694; ME=367145658
CONF='Confidence: risk=3 performance=3 security=3 correctness=2 reversibility=3'
APPROVE=$'[Sentinel] Round 1/3 · APPROVE\nAC1 PASS x\n'"$CONF"
pass=0; failed=0
ok() { pass=$((pass + 1)); }
bad() { echo "  FAIL: $1"; failed=$((failed + 1)); }

# fixture builders; each case edits them with jq before running
rev() { jq -n --arg b "$2" --arg c "$3" --argjson u "$1" '{user: {id: $u, login: "u\($u)"}, body: $b, commit_id: $c}'; }
base_pr() {
  rm -rf "$FIX"; mkdir -p "$FIX"
  jq -n --argjson u "$BR" --arg h "$H" '{number: 7, user: {id: $u, login: "factory-builder-agent[bot]"}, head: {sha: $h}, created_at: "2026-12-08T00:00:00Z", updated_at: "2026-12-08T01:00:00Z"}' > "$FIX/repos_$(tr / _ <<<$R)_pulls_7"
  jq -n --argjson r "$(rev $SE "$APPROVE" $H)" '[$r]' > "$FIX/repos_$(tr / _ <<<$R)_pulls_7_reviews"
  jq -n --argjson b "$BR" '[{sha: "aaaaaaaaaaaaaaaa", author: {id: $b, login: "factory-builder-agent[bot]"}, commit: {committer: {date: "2026-12-10T00:00:00Z"}}}]' > "$FIX/repos_$(tr / _ <<<$R)_pulls_7_commits"
}
edit() { local f; f="$FIX/repos_$(tr / _ <<<"$R")_$1"; jq "${@:2}" "$f" > "$f.x" && mv "$f.x" "$f"; }
base_push() {
  rm -rf "$FIX"; mkdir -p "$FIX"; local p; p="repos_$(tr / _ <<<"$R")"
  jq -n --arg m "$M" '[{number: 7, merged_at: "2026-12-10T00:00:00Z", base: {ref: "main"}, merge_commit_sha: $m}]' > "$FIX/${p}_commits_${M}_pulls"
  jq -n --arg k "merge:$R#7:$H" '{commit: {message: "Merge PR 7\n\n\($k)"}}' > "$FIX/${p}_commits_$M"
  jq -n --argjson u "$ME" --arg h "$H" '{number: 7, head: {sha: $h}, merged_by: {id: $u, login: "factory-merger-agent[bot]"}}' > "$FIX/${p}_pulls_7"
}

# run <name> <want-exit> <want-text> <attest args...>
run() {
  local name="$1" want="$2" text="$3" out rc=0; shift 3
  out="$(bash "$tmp/scripts/attest.sh" "$@" 2>&1)" || rc=$?
  if [[ "$rc" != "$want" ]]; then bad "$name: exit $rc, want $want: $out"
  elif ! grep -qF -- "$text" <<<"$out"; then bad "$name: output lacks '$text': $out"
  else ok; fi
}
pr() { run "$1" "$2" "$3" pr "$R" 7; }
push() { run "$1" "$2" "$3" push "$R" "$M"; }

echo "PR events (AC2)"
export AGENT_AUTHOR_SINCE=2026-12-09T00:00:00Z   # enforcing; the report-only cases below set 9999 themselves
base_pr;                                                                      pr "pass: author, approve, confidence" 0 "attest: PASS"
base_pr; pr_runtime="$(bash "$tmp/scripts/attest.sh" pr "$R" 7)"; grep -q 'runtime=[0-9]*s' <<<"$pr_runtime" && ok || bad "runtime is logged"
base_pr; edit pulls_7 '.user.id = 1';                                         pr "author is not the Breacher App" 1 "FAIL author:"
base_pr; echo '[]' > "$FIX/repos_$(tr / _ <<<$R)_pulls_7_reviews";            pr "no Sentinel review: clear pending reason" 1 "FAIL pending:"
base_pr; edit pulls_7_reviews ".[0].commit_id = \"$OLD\"";                    pr "Sentinel approved an older head" 1 "FAIL pending:"
base_pr; edit pulls_7_reviews '.[0].body |= sub("APPROVE"; "CHANGES")';       pr "latest review is CHANGES" 1 "FAIL verdict:"
base_pr; edit pulls_7_reviews ".[0].user.id = 1 | .[0].user.login = \"saltylvn\""; pr "approve posted by the Commander login" 1 "FAIL reviewer:"
base_pr; edit pulls_7_reviews ".[0].body = \"[Sentinel] Round 1/3 · APPROVE\\nAC1 PASS x\""; pr "no confidence line" 1 "FAIL confidence:"
base_pr; edit pulls_7_reviews '.[0].body |= sub("risk=3"; "risk=4")';          pr "confidence score out of range" 1 "FAIL confidence:"
base_pr; edit pulls_7_reviews ". + [$(rev 1 "[Sentinel] Round 1/3 · APPROVE" $H)]"; pr "extra [Sentinel] review by another author" 1 "FAIL forged:"
base_pr; edit pulls_7_reviews ". + [$(rev 1 "[Sentinel] Round 1/3 · APPROVE" $OLD)]"; pr "forged [Sentinel] review on an old commit still fails" 1 "FAIL forged:"
base_pr; edit pulls_7_reviews ". + [$(rev 1 "looks good" $H)]";                pr "an ordinary review by someone else is fine" 0 "attest: PASS"
base_pr; edit pulls_7_reviews ". = [$(rev $SE $'[Sentinel] Round 1/3 · CHANGES\n1. fix' $H), (.[0] | .body |= sub(\"Round 1\"; \"Round 2\"))]"; pr "CHANGES then APPROVE on the head passes" 0 "attest: PASS"
base_pr; edit pulls_7_reviews ". += [$(rev $SE $'[Sentinel] Round 2/3 · CHANGES\n1. fix' $H)]"; pr "APPROVE then a later CHANGES fails" 1 "FAIL verdict:"
# before the cutover (AGENT_AUTHOR_SINCE=9999): list what would fail, exit 0, say so; the same failures enforce after it
base_pr; edit pulls_7 '.user.id = 1'
AGENT_AUTHOR_SINCE=9999-12-31T00:00:00Z pr "not cut over: a wrong author is reported, not enforced" 0 "WOULD FAIL author:"
base_pr; edit pulls_7 '.user.id = 1'
AGENT_AUTHOR_SINCE=9999-12-31T00:00:00Z pr "not cut over: the report says so" 0 "REPORT ONLY: not enforced until the cutover"
base_pr; edit pulls_7_reviews '.[0].user.id = 1'
AGENT_AUTHOR_SINCE=9999-12-31T00:00:00Z pr "not cut over: forged Sentinel review is reported, not enforced" 0 "WOULD FAIL forged:"
base_pr; edit pulls_7 '.user.id = 1'
AGENT_AUTHOR_SINCE=2026-12-09T00:00:00Z pr "cut over: the same wrong author fails" 1 "FAIL author:"
base_pr; AGENT_AUTHOR_SINCE=9999-12-31T00:00:00Z pr "not cut over: a clean PR still passes" 0 "attest: PASS"
base_pr; GH_FAIL=1 AGENT_AUTHOR_SINCE=9999-12-31T00:00:00Z pr "not cut over: a GitHub outage is still an error, not a pass" 3 "lookup failed"
base_pr; edit pulls_7_commits '.[0].author.id = 1'
AGENT_AUTHOR_SINCE=2026-12-09T00:00:00Z pr "legacy PR (created and updated before the cutoff) keeps another author's commit" 0 "attest: PASS"
base_pr; edit pulls_7_commits '.[0].author.id = 1'; edit pulls_7 '.created_at = "2026-12-10T00:00:00Z" | .updated_at = "2026-12-10T00:00:00Z"'
AGENT_AUTHOR_SINCE=2026-12-09T00:00:00Z pr "PR created after the cutoff: another author's commit fails" 1 "FAIL commits:"
base_pr; edit pulls_7_commits '.[0].author.id = 1 | .[0].commit.committer.date = "2020-01-01T00:00:00Z"'; edit pulls_7 '.created_at = "2026-12-10T00:00:00Z" | .updated_at = "2026-12-10T00:00:00Z"'
AGENT_AUTHOR_SINCE=2026-12-09T00:00:00Z pr "backdated commit date does not exempt a post-cutoff PR" 1 "FAIL commits:"
base_pr; edit pulls_7_commits '.[0].author.id = 1'; edit pulls_7 '.updated_at = "2026-12-10T00:00:00Z"'
AGENT_AUTHOR_SINCE=2026-12-09T00:00:00Z pr "PR created before but updated after the cutoff is not legacy" 1 "FAIL commits:"
base_pr; edit pulls_7_commits '.[0].author.id = 1'; edit pulls_7 'del(.created_at)'
AGENT_AUTHOR_SINCE=2026-12-09T00:00:00Z pr "missing PR date counts as after the cutoff (fail closed)" 1 "FAIL commits:"
base_pr; edit pulls_7_commits '.[0].author = null'; edit pulls_7 '.created_at = "2026-12-10T00:00:00Z" | .updated_at = "2026-12-10T00:00:00Z"'
AGENT_AUTHOR_SINCE=2026-12-09T00:00:00Z pr "commit with no GitHub user after the cutoff" 1 "FAIL commits:"
base_pr; edit pulls_7 '.created_at = "2026-12-10T00:00:00Z" | .updated_at = "2026-12-10T00:00:00Z"'
AGENT_AUTHOR_SINCE=2026-12-09T00:00:00Z pr "Breacher App commits after the cutoff pass" 0 "attest: PASS"
base_pr; edit pulls_7_reviews '.[0].state = "DISMISSED"';                      pr "a dismissed APPROVE is not a verdict" 1 "FAIL pending:"
base_pr; edit pulls_7_reviews ". += [$(rev $SE $'[Sentinel] Round 2/3 · CHANGES\n1. fix' $H | jq '.state = "DISMISSED"')]"; pr "a dismissed later CHANGES does not void the live APPROVE" 0 "attest: PASS"
base_pr; edit pulls_7_reviews '.[0].state = "COMMENTED"';                      pr "a COMMENTED APPROVE review counts" 0 "attest: PASS"
base_pr; edit pulls_7 '.user.id = 1'; edit pulls_7_reviews '.[0].user.id = 1'
out="$(bash "$tmp/scripts/attest.sh" pr "$R" 7 2>&1 || true)"
[[ "$(grep -c 'attest: FAIL' <<<"$out")" -ge 2 ]] && ok || bad "every failure reason is listed: $out"
base_pr; GH_FAIL=1 pr "GitHub API down: lookup error, not a crash" 3 "lookup failed"
base_pr; rm "$FIX/repos_$(tr / _ <<<$R)_pulls_7_reviews";                     pr "missing reviews: lookup error" 3 "lookup failed"

echo "Push to main (AC3)"
base_push;                                                                    push "Merger App with the decision key" 0 "attest: PASS"
base_push; edit pulls_7 '.merged_by = {id: 1, login: "saltylvn"}';            push "Commander merge" 0 "attest: PASS"
base_push; edit pulls_7 ".merged_by.id = $BR";                                push "merged by the Breacher App" 1 "FAIL merger:"
base_push; edit pulls_7 ".merged_by.id = $SE";                                push "merged by the Sentinel App" 1 "FAIL merger:"
base_push; edit pulls_7 '.merged_by = {id: 5, login: "someone"}';             push "merged by someone else" 1 "FAIL merger:"
base_push; edit pulls_7 '.merged_by = null';                                  push "no merger recorded" 1 "FAIL merger:"
base_push; edit "commits_$M" '.commit.message = "Merge PR 7"';                push "Merger App without a decision key" 1 "FAIL decision-key:"
base_push; edit "commits_$M" ".commit.message = \"merge:$R#7:$OLD\"";         push "decision key for another head" 1 "FAIL decision-key:"
base_push; echo '[]' > "$FIX/repos_$(tr / _ <<<$R)_commits_${M}_pulls";       push "direct push: no PR" 1 "FAIL direct-push:"
base_push; edit "commits_${M}_pulls" '.[0].merged_at = null';                 push "PR not merged" 1 "FAIL direct-push:"
base_push; edit "commits_${M}_pulls" '.[0].base.ref = "dev"';                 push "PR merged into another branch" 1 "FAIL direct-push:"
base_push; edit "commits_${M}_pulls" ".[0].merge_commit_sha = \"$OLD\"";      push "commit is not the PR's merge commit" 1 "FAIL direct-push:"
base_push; GH_FAIL=1 push "GitHub API down" 3 "lookup failed"

echo "Usage"
run "no args" 2 "usage:"
run "bad repo" 2 "usage:" pr "x;y" 7
run "bad pr number" 2 "bad PR number" pr "$R" "7;id"
run "bad sha" 2 "bad sha" push "$R" main
run "bad mode" 2 "usage:" nope "$R" 7

echo "Workflow"
wf="$here/.github/workflows/attest.yml"
grep -q '^    name: factory-attest$' "$wf" && ok || bad "job is named factory-attest"
grep -qE '^  contents: read$' "$wf" && grep -qE '^  pull-requests: read$' "$wf" && ok || bad "permissions are contents+pull-requests read"
grep -qE '\$\{\{ *secrets' "$wf" && bad "workflow uses no secrets" || ok
grep -E '^\s+- uses: ' "$wf" | grep -qvE '@[0-9a-f]{40}( |$)' && bad "every action is pinned by full SHA" || ok
for t in pull_request: pull_request_review: push:; do grep -q "^  $t" "$wf" && ok || bad "trigger $t"; done
grep -n '\${{' "$wf" | grep -v 'env\|group:\|GH_TOKEN\|EVENT:\|REPO:\|PR_NUMBER:\|SHA:' | grep -q . && bad "expressions only in env: and concurrency" || ok

echo "$pass passed, $failed failed"
[[ $failed -eq 0 ]]
