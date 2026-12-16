#!/usr/bin/env bash
# Tests for skills/dispatch/scripts/merge-gate.sh with a stubbed gh, a stubbed risk-check.sh and the real
# settings.sh. Linear is mocked by the script's contract: it never calls Linear, it prints ACTIONS=<json>
# for dispatch to apply, and the tests assert on that. No network.
# Usage: bash tests/merge-gate.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/scripts"
cp "$here/skills/dispatch/scripts/merge-gate.sh" "$here/skills/dispatch/scripts/settings.sh" "$here/skills/dispatch/scripts/decision.sh" "$tmp/scripts/"
script="$tmp/scripts/merge-gate.sh"

cat > "$tmp/scripts/risk-check.sh" <<'STUB'
#!/usr/bin/env bash
# Stub: exits $RISK_EXIT (default 0) and logs its arguments. RISK_MOVE_HEAD=1 simulates a push during the check.
echo "$*" >> "$RISK_LOG"
if [ "${RISK_MOVE_HEAD:-0}" = 1 ]; then jq '.headRefOid = "3333333333333333333333333333333333333333"' "$FIX_PR" > "$FIX_PR.x" && mv "$FIX_PR.x" "$FIX_PR"; fi
if [ "${RISK_EXIT:-0}" = 0 ]; then printf 'RISK=low\nREASON=no risky paths, 3 lines\n'; exit 0; fi
printf 'RISK=risky\nREASON=scripts/check.sh matches scripts/*\n'; exit "$RISK_EXIT"
STUB
cat > "$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
# Stub: "pr view" prints $FIX_PR (as merged once "pr merge" ran), "pr merge" succeeds unless MERGE_FAIL=1,
# "run list" prints $FIX_RUNS. GH_FAIL=1 fails every call. Every call is logged. The two contents reads (ops/dispatch.env
# and ops/factory-settings.md on the remote main branch) are served from $REMOTE_ENV and $REMOTE_SETTINGS; REMOTE_MODE
# breaks the first, REMOTE_SETTINGS_MODE the second (tests/fixtures/gh-contents.sh modes).
echo "$*" >> "$GH_LOG"
[ "${GH_FAIL:-0}" = 1 ] && { echo "HTTP 502" >&2; exit 1; }
case "$1 $2" in
  "pr view")  if [ -e "$MERGED_MARK" ]; then jq '.state = "MERGED" | .mergeCommit = {oid: "feedface00000000000000000000000000000000"}' "$FIX_PR"; else cat "$FIX_PR"; fi ;;
  "pr merge") echo "${GH_TOKEN:-none}" >> "$MERGE_TOKEN_LOG"; [ "${MERGE_FAIL:-0}" = 1 ] && { echo "merge conflict" >&2; exit 1; }; touch "$MERGED_MARK" ;;
  "run list") cat "$FIX_RUNS" ;;
  "api repos/"*) [ "${REST_FAIL:-0}" = 1 ] && { echo "HTTP 502" >&2; exit 1; }
    case "$*" in "api repos/saltylvn/the-factory/pulls/7") cat "$FIX_REST_PR" ;;
      *) echo "unexpected gh api call: $*" >&2; exit 1 ;; esac ;;
  "api --paginate") case "$*" in "api --paginate repos/saltylvn/the-factory/pulls/7/reviews") [ "${REST_FAIL:-0}" = 1 ] && { echo "HTTP 502" >&2; exit 1; }; cat "$FIX_REST_REVIEWS" ;;
      *) echo "unexpected gh api call: $*" >&2; exit 1 ;; esac ;;
  "api --hostname") case "$*" in
      "api --hostname github.com repos/saltylvn/the-factory/contents/ops/dispatch.env?ref=refs/heads/main") bash "$GH_CONTENTS" "$REMOTE_ENV" ;;
      "api --hostname github.com repos/saltylvn/the-factory/contents/ops/factory-settings.md?ref=refs/heads/main")
        REMOTE_MODE="${REMOTE_SETTINGS_MODE:-ok}" REMOTE_PATH=ops/factory-settings.md bash "$GH_CONTENTS" "$REMOTE_SETTINGS" ;;
      *) echo "unexpected gh api call: $*" >&2; exit 1 ;; esac ;;
  *) echo "unexpected gh call: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gh" "$tmp/scripts/risk-check.sh"
# SLTY-179: the gate reads $FACTORY_ROOT/scripts/{identity,verify-actors,app-token}.sh; the stub token script prints
# tok-merger unless NO_TOKEN=1 (exit 8, like app-token.sh failing closed).

export PATH="$tmp/bin:$PATH" GH_LOG="$tmp/gh.log" RISK_LOG="$tmp/risk.log" FIX_PR="$tmp/pr.json" FIX_RUNS="$tmp/runs.json"
# The CI job exports its own GH_TOKEN: clear it, so "the ambient login" here means no token, as on the Mac.
unset GH_TOKEN GITHUB_TOKEN
export MERGED_MARK="$tmp/merged" MERGE_TOKEN_LOG="$tmp/merge-tokens.log" DISPATCH_NOW=2026-12-08T10:00:00-0800
export FIX_REST_PR="$tmp/rest-pr.json" FIX_REST_REVIEWS="$tmp/rest-reviews.json"
# OPS-238: the settings come from the remote default branch ($REMOTE_ENV and $REMOTE_SETTINGS stand in for it, served by
# the gh stub); FACTORY_TEST=1 is the only way FACTORY_ROOT may point the scripts at a test root.
export REMOTE_ENV="$tmp/remote/dispatch.env" REMOTE_SETTINGS="$tmp/remote/factory-settings.md" GH_CONTENTS="$here/tests/fixtures/gh-contents.sh" FACTORY_TEST=1
mkdir -p "$tmp/remote"

pass=0; fail=0
_not() { ! "$@"; }
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }

R=saltylvn/the-factory; BID=151; SID=111; MID=141; HEAD=1111111111111111111111111111111111111111; OLD=0000000000000000000000000000000000000000
# reset: a fresh root, log dir and an all-passing PR (CI green, Sentinel APPROVE on the head, no labels).
reset() {
  rm -rf "$tmp/root" "$MERGED_MARK"; mkdir -p "$tmp/root/ops" "$tmp/root/logs"
  printf '# registry\nFactory\tsaltylvn/the-factory\t.\tbash scripts/check.sh\tready\t-\nProto\tsaltylvn/proto-p1\tprojects/_sandbox/proto-p1\t-\tready\t-\n' > "$tmp/root/ops/projects.tsv"
  export FACTORY_ROOT="$tmp/root" DISPATCH_LOG="$tmp/root/logs/dispatch.log"
  printf '# test config\nMERGE_GATE_REVIEWER=saltylvn\nMERGE_GATE_ENABLED=1\nIDENTITY_MODE=legacy\n' > "$tmp/root/ops/dispatch.env"
  mkdir -p "$tmp/root/scripts"; cp "$here/scripts/identity.sh" "$here/scripts/verify-actors.sh" "$tmp/root/scripts/"
  # trust-check.sh stand-in (its own tests are tests/identities-trust.test.sh): TRUST_FAIL=1 -> exit 10, like a registry
  # that differs from main; the named files are logged so the test can see what the gate asked about.
  printf '#!/usr/bin/env bash\necho "$*" >> "%s"\necho "GH_HOST=${GH_HOST-unset} GH_TOKEN=${GH_TOKEN-unset} PATH=$PATH" >> "%s.env"\n[ "${TRUST_FAIL:-0}" = 1 ] && exit 10\nexit 0\n' "$tmp/trust.log" "$tmp/trust.log" > "$tmp/root/scripts/trust-check.sh"
  : > "$tmp/trust.log"; unset TRUST_FAIL
  printf '#!/usr/bin/env bash\n[ "${NO_TOKEN:-0}" = 1 ] && exit 8\n[ "$1" = merger ] && [ "$2" = "%s" ] || exit 2\necho tok-merger\n' "$R" > "$tmp/root/scripts/app-token.sh"
  mkreg "commander=saltylvn,5,-" "sentinel=sentinel-bot[bot],$SID,222" "merger=merge-bot[bot],$MID,142" "breacher=breach-bot[bot],$BID,152"
  : > "$MERGE_TOKEN_LOG"; unset NO_TOKEN REST_FAIL
  rest_fix "$BID" "[$(rest_review "$SID" sentinel-bot[bot])]"
  cp "$here/skills/dispatch/scripts/settings.sh" "$tmp/scripts/settings.sh"
  : > "$GH_LOG"; : > "$RISK_LOG"; unset RISK_EXIT MERGE_FAIL GH_FAIL RISK_MOVE_HEAD REMOTE_MODE REMOTE_SETTINGS_MODE PIPED_DOC MAIN_DOC INPUT_JQ
  MODE=express; REPOS="{\"$R\": \"express\"}"; LABELS='["agent-ok","Feature"]'
  pr_fix '[{"__typename":"CheckRun","status":"COMPLETED","conclusion":"SUCCESS"},{"__typename":"CheckRun","name":"factory-attest","workflowName":"Attest","status":"COMPLETED","conclusion":"SUCCESS"},{"__typename":"StatusContext","state":"SUCCESS"}]' \
    "[$(review APPROVE "$HEAD" 2026-12-08T09:00:00Z)]" '[]'
  printf '[{"status":"completed","conclusion":"success"}]\n' > "$FIX_RUNS"
}
# review <verdict> <commit> <at> [author] [state] [body]: a Sentinel review (author saltylvn, state COMMENTED by default)
review() { jq -cn --arg v "$1" --arg c "$2" --arg at "$3" --arg a "${4:-saltylvn}" --arg s "${5:-COMMENTED}" --arg b "${6:-}" \
  '{author: {login: $a}, state: $s, includesCreatedEdit: false, body: (if $b == "" then "[Sentinel] Round 1/3 · \($v)\nHead: x" else $b end), submittedAt: $at, commit: {oid: $c}}'; }
pr_fix() { jq -n --arg h "$HEAD" --argjson ci "$1" --argjson rv "$2" --argjson lb "$3" \
  '{state: "OPEN", headRefOid: $h, baseRefName: "main", body: "What and why\n\nCloses OPS-7\n", labels: $lb, reviews: $rv, statusCheckRollup: $ci, mergeCommit: null}' > "$FIX_PR"; }
set_pr() { jq "$1" "$FIX_PR" > "$tmp/x" && mv "$tmp/x" "$FIX_PR"; }
doc() { printf 'Factory settings\n\n```json\n%s\n```\n' "$(jq -cn --arg m "$MODE" --argjson r "$REPOS" '{version: 1, mode: $m, repos: $r, updatedAt: "2026-12-08T00:00:00Z"}')"; }
# PR #138 finding: the piped doc is never read (the settings are ops/factory-settings.md on main). PIPED_DOC overrides what
# is piped, INPUT_JQ edits the input (for example 'del(.doc)'); by default the piped doc equals the main copy (headsync).
input() { jq -cn --arg d "${PIPED_DOC-$(doc)}" --argjson l "$LABELS" --arg id "${TICKET:-OPS-7}" '{doc: $d, ticket: {id: $id, labels: $l}}' | jq -c "${INPUT_JQ:-.}"; }
automerged() { [ -e "$DISPATCH_LOG" ] && grep -c 'Auto-merged' "$DISPATCH_LOG" || echo 0; }
gate() { m0="$(merged_calls)"; a0="$(automerged)"; out="$(input | bash "$script" "${1:-$R}" "${2:-7}" 2>"$tmp/err")" && code=0 || code=$?; }
watch() { out="$(bash "$script" watch </dev/null 2>"$tmp/err")" && code=0 || code=$?; }
actions() { grep '^ACTIONS=' <<<"$out" | cut -d= -f2-; }
merged_calls() { grep -c '^pr merge' "$GH_LOG" || true; }
# OPS-171: the slug each hold reason must suggest (risk, labels, settings -> deliberate-approval; CI, approval, merge -> failed-verification)
slug_for() { case "$1" in ci|sentinel|merge|identity*|attest*) echo failed-verification ;; *) echo deliberate-approval ;; esac; }
hold() { # hold <reason>: no merge, GATE=hold REASON=<reason>, ticket to Needs Commander with the reason
  t [ "$code" -eq 1 ]; t grep -qx "GATE=hold REASON=$1" <<<"$out"; t [ "$(merged_calls)" -eq "$m0" ]
  t [ "$(actions | jq -r '.[0].state')" = "Needs Commander" ]; t [ "$(actions | jq -r '.[0].id')" = "${TICKET:-OPS-7}" ]
  t grep -q "^\[Overwatch\] Needs Commander: merge gate held $R#7: $1" < <(actions | jq -r '.[0].comment')
  t [ "$(actions | jq -r '.[0].comment' | tail -1)" = "Suggested reason: $(slug_for "$1")" ]   # OPS-171: the last line
  t [ "$(automerged)" -eq "$a0" ]; }

# --- OPS-192: ops/dispatch.env is read from the main checkout's HEAD, not the working copy ---
# headsync commits the root's current ops/dispatch.env (or its absence) so the older tests, which write the file
# directly, run against a clean checkout. reset and gate sync first; the OPS-192 tests call gate_base to keep control.
cp "$here/skills/dispatch/scripts/settings-main.sh" "$tmp/scripts/"   # a new line: the file list at the top is not edited
git_() { git -C "$tmp/root" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
# OPS-238: headsync also makes the remote copy match the disk (absent on disk -> absent on the remote).
# PR #138 finding: the settings are the file ops/factory-settings.md, written from doc() (the test's MODE and REPOS; MAIN_DOC
# overrides the text) and committed and served as the remote copy like ops/dispatch.env. A fixture change: the older tests
# still get the settings they name, now as the main copy; the doc on stdin carries the same text and is not read.
syncone() { if [ -e "$1" ]; then cp "$1" "$2"; else rm -f "$2"; fi; }
remotesync() { syncone "$tmp/root/ops/dispatch.env" "$REMOTE_ENV"; syncone "$tmp/root/ops/factory-settings.md" "$REMOTE_SETTINGS"; }
headsync() { [ -d "$tmp/root/.git" ] || git_ init -q
  if [ -n "${MAIN_DOC+x}" ]; then printf '%s' "$MAIN_DOC"; else doc; fi > "$tmp/root/ops/factory-settings.md"
  git_ add -A -- ops/dispatch.env ops/factory-settings.md; git_ commit -q --allow-empty -m sync; remotesync; }
# OPS-171: the gate validates its slugs with reason.sh from <root>/skills/reason/scripts and the list in <root>/playbook
eval "$(declare -f reset | sed '1s/^reset /reset_base /')"; reset() { reset_base; headsync
  mkdir -p "$tmp/root/skills/reason/scripts" "$tmp/root/playbook/patterns"
  cp "$here/skills/reason/scripts/reason.sh" "$tmp/root/skills/reason/scripts/"; cp "$here/playbook/patterns/accountability.md" "$tmp/root/playbook/patterns/"; }
eval "$(declare -f gate | sed '1s/^gate /gate_base /')"; gate() { headsync; gate_base "$@"; }
# commit_env <text>: HEAD gets this ops/dispatch.env; the working copy is left as it is
commit_env() { local keep; keep="$(cat "$tmp/root/ops/dispatch.env")"; printf '%s\n' "$1" > "$tmp/root/ops/dispatch.env"
  git_ add ops/dispatch.env; git_ commit -q -m env; printf '%s\n' "$keep" > "$tmp/root/ops/dispatch.env"; }
ON=$'MERGE_GATE_REVIEWER=saltylvn\nMERGE_GATE_ENABLED=1\nIDENTITY_MODE=legacy'; OFF=$'MERGE_GATE_REVIEWER=saltylvn\nIDENTITY_MODE=legacy'

# SLTY-179/182: REST fixtures (user ids), and the registry with the three Apps' ids filled in.
mkreg() { awk -F'\t' -v OFS='\t' -v spec="$(IFS=';'; echo "$*")" '
    BEGIN { n = split(spec, s, ";"); for (i = 1; i <= n; i++) { split(s[i], kv, "="); split(kv[2], f, ","); m[kv[1]] = f[1] "\t" f[2] "\t" f[3] } }
    /^#/ || $0 == "" { print; next }
    $1 in m { split(m[$1], f, "\t"); $2 = f[1]; $3 = f[2]; $4 = f[3] }
    { print }' "$here/ops/identities.tsv" > "$tmp/root/ops/identities.tsv"; }
rest_review() { jq -cn --arg id "$1" --arg l "$2" --arg c "$HEAD" '{id: 1, user: {login: $l, id: ($id | tonumber)}, state: "COMMENTED", commit_id: $c,
  submitted_at: "2026-12-08T09:00:00Z", body: "[Sentinel] Round 1/3 · APPROVE\nHead: x"}'; }
rest_fix() { jq -cn --arg a "$1" '{number: 7, user: {login: "breach-bot[bot]", id: ($a | tonumber)}}' > "$FIX_REST_PR"; printf '%s\n' "$2" > "$FIX_REST_REVIEWS"; }
# strict_on: IDENTITY_MODE=strict on the remote copy of ops/dispatch.env (and the gate's Sentinel review under the App's login)
strict_on() { printf '# test config\nMERGE_GATE_ENABLED=1\nIDENTITY_MODE=%s\n' "${1:-strict}" > "$tmp/root/ops/dispatch.env"
  set_pr '.reviews[0].author.login = "sentinel-bot"'; }

# --- all checks pass ---
test_all_pass_merges() { reset; gate
  t [ "$code" -eq 0 ]; t grep -qx 'GATE=merge REASON=all-checks' <<<"$out"
  t grep -qx "pr merge 7 --repo $R --squash --match-head-commit $HEAD --body Merged-by: merge-gate" "$GH_LOG"
  t grep -qxF "$DISPATCH_NOW	[Overwatch] Auto-merged $R#7" "$DISPATCH_LOG"
  t [ "$(actions | jq -r '.[0].state')" = Done ]
  t grep -q "^\[Overwatch\] Auto-merged $R#7" < <(actions | jq -r '.[0].comment')
  t grep -q "	merged	$R	7	$HEAD	feedface00000000000000000000000000000000	OPS-7	main$" "$tmp/root/logs/merge-gate.tsv"; }
test_log_line_passes_budget() { reset; gate; local c=0; printf '[]' | bash "$here/skills/dispatch/scripts/budget.sh" check >/dev/null 2>&1 || c=$?
  t [ "$c" -eq 0 ]; }
test_prototype_exempt_from_mode() { reset; MODE=guarded; REPOS='{"saltylvn/proto-p1": "prototype"}'; gate saltylvn/proto-p1 7
  t [ "$code" -eq 0 ]; t grep -qx 'saltylvn/proto-p1 7 prototype' "$RISK_LOG"; }
test_express_risk_default_lane() { reset; gate; t grep -qx "$R 7" "$RISK_LOG"; }

# --- each check failing alone, in order ---
test_ci_red()       { reset; set_pr '.statusCheckRollup[0].conclusion = "FAILURE"'; gate; hold ci; }
test_ci_pending()   { reset; set_pr '.statusCheckRollup[0] = {__typename: "CheckRun", status: "IN_PROGRESS", conclusion: ""}'; gate; hold ci; }
test_ci_none()      { reset; set_pr '.statusCheckRollup = []'; gate; hold ci; }
test_no_sentinel()  { reset; set_pr '.reviews = []'; gate; hold sentinel; }
test_sentinel_changes() { reset; set_pr ".reviews = [$(review CHANGES "$HEAD" 2026-12-08T09:00:00Z)]"; gate; hold sentinel; }
test_latest_verdict_wins() { reset; set_pr ".reviews = [$(review APPROVE "$HEAD" 2026-12-08T08:00:00Z), $(review CHANGES "$HEAD" 2026-12-08T09:00:00Z)]"; gate; hold sentinel; }
test_stale_approval_after_push() { reset; set_pr ".reviews = [$(review APPROVE "$OLD" 2026-12-08T09:00:00Z)]"; gate; hold sentinel
  t grep -q "latest Sentinel verdict is on 0000000, head is 1111111" < <(actions | jq -r '.[0].comment'); }
test_non_sentinel_review_ignored() { reset; set_pr '.reviews = [{body: "LGTM, APPROVE", submittedAt: "2026-12-08T09:00:00Z", commit: {oid: "'"$HEAD"'"}}]'; gate; hold sentinel; }
# GitHub ticket ids (GH-<n>): the gate closes them on "Closes GH-<n>" at a word boundary, and ACTIONS name them.
test_gh_ticket_merges_and_is_done() { reset; TICKET=GH-7; set_pr '.body = "What and why\n\nCloses GH-7\n"'; gate; t [ "$code" -eq 0 ]; t grep -qx 'GATE=merge REASON=all-checks' <<<"$out"
  t [ "$(actions | jq -c '[.[0].id, .[0].state]')" = '["GH-7","Done"]' ]; TICKET=; }
test_gh_ticket_prefix_of_another_does_not_close() { reset; TICKET=GH-7; set_pr '.body = "Closes GH-70\n"'; gate; hold labels; TICKET=; }
test_gh_ticket_hold_names_the_ticket() { reset; TICKET=GH-7; set_pr '.body = "Closes GH-7\n"'; LABELS='["Feature"]'; gate; hold labels; TICKET=; }
test_ticket_not_agent_ok() { reset; LABELS='["Feature"]'; gate; hold labels; }
test_ticket_human()   { reset; LABELS='["agent-ok","human"]'; gate; hold labels; }
test_pr_customer_facing() { reset; set_pr '.labels = [{name: "customer-facing"}]'; gate; hold labels; }
test_mode_guarded()   { reset; MODE=guarded; gate; hold settings; }
test_repo_guarded()   { reset; REPOS="{\"$R\": \"guarded\"}"; gate; hold settings; }
test_repo_unlisted()  { reset; REPOS='{}'; gate; hold settings; }
test_repo_off()       { reset; REPOS="{\"$R\": \"off\"}"; gate; hold settings; }
test_bad_settings_doc() { reset; MAIN_DOC='no json here' gate; hold settings; }   # PR #138: the bad text is the main copy now, not the piped doc
# No per-run audit: the settings are the file on main (changed only by PR); a leftover stamp is ignored.
test_settings_audit_stamp_is_not_read() { reset; echo stale > "$tmp/root/logs/settings-audited"; gate; t [ "$code" -eq 0 ]; t grep -qx 'GATE=merge REASON=all-checks' <<<"$out"; }
test_express_paused() { reset; echo "main CI red" > "$tmp/root/logs/express-paused"; gate; hold settings; }
test_risky()          { reset; export RISK_EXIT=1; gate; hold risk; t grep -q 'scripts/check.sh matches' < <(actions | jq -r '.[0].comment'); }
test_risk_error()     { reset; export RISK_EXIT=2; gate; hold risk; }
test_order_first_failure_named() { reset; set_pr '.statusCheckRollup[0].conclusion = "FAILURE"'; MODE=guarded; export RISK_EXIT=1; gate; hold ci
  t [ ! -s "$RISK_LOG" ]; }
test_merge_refused() { reset; export MERGE_FAIL=1; gate; t [ "$code" -eq 1 ]; t grep -qx 'GATE=hold REASON=merge' <<<"$out"
  t [ "$(actions | jq -r '.[0].state')" = "Needs Commander" ]; t [ ! -e "$DISPATCH_LOG" ]
  t [ "$(actions | jq -r '.[0].comment' | tail -1)" = 'Suggested reason: failed-verification' ]; }

# --- fail closed on missing or unreadable input ---
test_gh_unreadable() { reset; export GH_FAIL=1; gate; t [ "$code" -eq 1 ]; t grep -qx 'GATE=hold REASON=ci' <<<"$out"; t [ ! -e "$MERGED_MARK" ]; }
test_malformed_pr_json() { reset; echo '{"state":"OPEN"}' > "$FIX_PR"; gate; t [ "$code" -eq 1 ]; t grep -qx 'GATE=hold REASON=ci' <<<"$out"; t [ "$(merged_calls)" -eq 0 ]; }
test_bad_stdin() { reset; out="$(echo 'not json' | bash "$script" "$R" 7 2>/dev/null)" && code=0 || code=$?
  t [ "$code" -eq 2 ]; t grep -qx 'GATE=hold REASON=input' <<<"$out"; t [ "$(actions)" = '[]' ]; t [ ! -s "$GH_LOG" ]; }
test_missing_stdin_ticket() { reset; out="$(jq -cn --arg d "$(doc)" '{doc: $d}' | bash "$script" "$R" 7 2>/dev/null)" && code=0 || code=$?
  t [ "$code" -eq 2 ]; t grep -qx 'GATE=hold REASON=input' <<<"$out"; }
test_bad_args() { reset; out="$(input | bash "$script" 'not a repo' 7 2>/dev/null)" && code=0 || code=$?; t [ "$code" -eq 2 ]
  out="$(input | bash "$script" "$R" 7x 2>/dev/null)" && code=0 || code=$?; t [ "$code" -eq 2 ]; t [ ! -s "$GH_LOG" ]; }
test_kill_switch() { reset; touch "$tmp/root/.kill-switch"; gate; t [ "$code" -eq 3 ]; t [ ! -s "$GH_LOG" ]; t [ "$(actions)" = '[]' ]; }

# --- holds are reported once per head and reason; idempotent after a merge ---
test_same_hold_reported_once() { reset; MODE=guarded; gate; hold settings; gate
  t [ "$code" -eq 1 ]; t grep -qx 'GATE=hold REASON=settings' <<<"$out"; t [ "$(actions)" = '[]' ]; }
test_new_head_reports_again() { reset; MODE=guarded; gate; HEAD=2222222222222222222222222222222222222222; set_pr ".headRefOid = \"$HEAD\""; gate
  t [ "$(actions | jq -r '.[0].state')" = "Needs Commander" ]; HEAD=1111111111111111111111111111111111111111; }
test_run_after_merge_does_nothing() { reset; gate; t [ "$code" -eq 0 ]; cp "$DISPATCH_LOG" "$tmp/log1"; cp "$tmp/root/logs/merge-gate.tsv" "$tmp/state1"; gate
  t [ "$code" -eq 0 ]; t grep -qx 'GATE=skip REASON=merged' <<<"$out"; t [ "$(merged_calls)" -eq 1 ]; t [ "$(actions)" = '[]' ]
  t cmp -s "$DISPATCH_LOG" "$tmp/log1"; t cmp -s "$tmp/root/logs/merge-gate.tsv" "$tmp/state1"; }
test_closed_pr_skipped() { reset; set_pr '.state = "CLOSED"'; gate; t [ "$code" -eq 0 ]; t grep -qx 'GATE=skip REASON=closed' <<<"$out"; t [ "$(merged_calls)" -eq 0 ]; }

# --- watch main CI on the next run ---
test_watch_green() { reset; gate; watch; t [ "$code" -eq 0 ]; t grep -qx "WATCH=green REPO=$R PR=7 SHA=feedface00000000000000000000000000000000" <<<"$out"
  t grep -qx "run list --repo $R --branch main --commit feedface00000000000000000000000000000000 --json status,conclusion" "$GH_LOG"
  t [ "$(actions)" = '[]' ]; t [ ! -e "$tmp/root/logs/express-paused" ]
  watch; t [ "$(grep -c '^WATCH=' <<<"$out" || true)" -eq 0 ]; }
test_watch_red() { reset; gate; printf '[{"status":"completed","conclusion":"success"},{"status":"completed","conclusion":"failure"}]\n' > "$FIX_RUNS"; watch
  t [ "$code" -eq 0 ]; t grep -qx "WATCH=red REPO=$R PR=7 SHA=feedface00000000000000000000000000000000" <<<"$out"
  t [ -s "$tmp/root/logs/express-paused" ]; t grep -qx 'FLAG=express-paused' <<<"$out"
  t grep -qx 'REVERT=git fetch origin && git switch -c revert-pr-7 origin/main && git revert --no-edit feedface00000000000000000000000000000000' <<<"$out"
  t [ "$(actions | jq -r '.[0].state')" = "Needs Commander" ]; t [ "$(actions | jq -r '.[0].id')" = OPS-7 ]
  t grep -qF 'git revert --no-edit feedface00000000000000000000000000000000' < <(actions | jq -r '.[0].comment')
  t [ "$(actions | jq -r '.[0].comment' | tail -1)" = 'Suggested reason: failed-verification' ]
  t [ "$(grep -c '^pr merge' "$GH_LOG")" -eq 1 ]; t [ "$(grep -c 'revert' "$GH_LOG" || true)" -eq 0 ]
  watch; t [ "$(actions)" = '[]' ]
  rm -f "$MERGED_MARK"; gate; hold settings; }
test_watch_pending_retries() { reset; gate; printf '[{"status":"in_progress","conclusion":""}]\n' > "$FIX_RUNS"; watch
  t grep -qx "WATCH=pending REPO=$R PR=7 SHA=feedface00000000000000000000000000000000" <<<"$out"; t [ "$(actions)" = '[]' ]
  printf '[]\n' > "$FIX_RUNS"; watch; t grep -q '^WATCH=pending' <<<"$out"
  printf '[{"status":"completed","conclusion":"success"}]\n' > "$FIX_RUNS"; watch; t grep -q '^WATCH=green' <<<"$out"; }
test_watch_gh_error_not_green() { reset; gate; export GH_FAIL=1; watch; t grep -q '^WATCH=error' <<<"$out"; unset GH_FAIL
  watch; t grep -q '^WATCH=green' <<<"$out"; }
test_watch_nothing_merged() { reset; watch; t [ "$code" -eq 0 ]; t [ "$(actions)" = '[]' ]; t [ ! -s "$GH_LOG" ]; }

# --- Sentinel round 1 findings (OPS-88) ---
# Who posted the verdict, its state, where the verdict line sits, and native change requests.
test_other_author_approve() { reset; set_pr ".reviews = [$(review APPROVE "$HEAD" 2026-12-08T09:00:00Z mallory)]"; gate; hold sentinel; }
test_dismissed_approve() { reset; set_pr ".reviews = [$(review APPROVE "$HEAD" 2026-12-08T09:00:00Z saltylvn DISMISSED)]"; gate; hold sentinel; }
test_pending_approve() { reset; set_pr ".reviews = [$(review APPROVE "$HEAD" 2026-12-08T09:00:00Z saltylvn PENDING)]"; gate; hold sentinel; }
test_native_approved_state_counts() { reset; set_pr ".reviews = [$(review APPROVE "$HEAD" 2026-12-08T09:00:00Z saltylvn APPROVED)]"; gate; t [ "$code" -eq 0 ]; }
test_approval_on_later_line() { reset
  set_pr ".reviews = [$(review APPROVE "$HEAD" 2026-12-08T09:00:00Z saltylvn COMMENTED $'Looks fine\n[Sentinel] Round 1/3 · APPROVE')]"; gate; hold sentinel; }
test_verdict_line_must_end() { reset
  set_pr ".reviews = [$(review APPROVE "$HEAD" 2026-12-08T09:00:00Z saltylvn COMMENTED '[Sentinel] Round 1/3 · APPROVED-ish')]"; gate; hold sentinel; }
test_later_changes_after_approve() { reset
  set_pr ".reviews = [$(review APPROVE "$HEAD" 2026-12-08T08:00:00Z), $(review ESCALATE "$HEAD" 2026-12-08T09:00:00Z)]"; gate; hold sentinel; }
test_spoofed_later_approve_ignored() { reset
  set_pr ".reviews = [$(review ESCALATE "$HEAD" 2026-12-08T08:00:00Z), $(review APPROVE "$HEAD" 2026-12-08T09:00:00Z mallory)]"; gate; hold sentinel; }
test_native_changes_requested() { reset
  set_pr ".reviews += [$(review x "$HEAD" 2026-12-08T09:30:00Z bob CHANGES_REQUESTED 'Please fix')]"; gate; hold sentinel; }
test_changes_requested_then_approved_by_same_author() { reset
  set_pr ".reviews += [$(review x "$HEAD" 2026-12-08T09:10:00Z bob CHANGES_REQUESTED 'fix'), $(review x "$HEAD" 2026-12-08T09:20:00Z bob APPROVED 'ok')]"; gate; t [ "$code" -eq 0 ]; }
test_reviewer_not_configured() { reset; printf 'MERGE_GATE_ENABLED=1\nMERGE_GATE_REVIEWER=\n' > "$tmp/root/ops/dispatch.env"; gate; hold sentinel; }
# OPS-238: no copy on the remote default branch is settings-unreadable (was an empty config, REASON=sentinel).
test_config_missing() { reset; rm -f "$tmp/root/ops/dispatch.env"; gate; hold settings-unreadable; }
test_gate_disabled_until_ops165() { reset; printf 'MERGE_GATE_REVIEWER=saltylvn\nIDENTITY_MODE=legacy\n' > "$tmp/root/ops/dispatch.env"; gate; hold settings
  t grep -q 'OPS-165' < <(actions | jq -r '.[0].comment'); }
test_gate_enabled_must_be_1() { reset; printf 'MERGE_GATE_REVIEWER=saltylvn\nMERGE_GATE_ENABLED=yes\nIDENTITY_MODE=legacy\n' > "$tmp/root/ops/dispatch.env"; gate; hold settings; }
test_repo_config_ships_disabled() { t grep -qx 'MERGE_GATE_REVIEWER=saltylvn' "$here/ops/dispatch.env"
  t [ "$(grep -cE '^MERGE_GATE_ENABLED=' "$here/ops/dispatch.env" || true)" -eq 0 ]; }
# Edited reviews: editing keeps submittedAt and commit.oid, so an edited verdict never counts (fail closed).
test_edited_approve_holds() { reset; set_pr '.reviews[0].includesCreatedEdit = true'; gate; hold sentinel
  t grep -q 'approval:edited' < <(actions | jq -r '.[0].comment'); }
test_edited_changes_turned_approve_holds() { reset
  set_pr ".reviews = [$(review APPROVE "$HEAD" 2026-12-08T08:00:00Z), ($(review APPROVE "$HEAD" 2026-12-08T09:00:00Z) | .includesCreatedEdit = true)]"; gate; hold sentinel; }
test_unedited_approve_passes() { reset; gate; t [ "$code" -eq 0 ]; }
test_edit_field_missing_holds() { reset; set_pr 'del(.reviews[0].includesCreatedEdit)'; gate; hold sentinel; }
# gh has no per-subfield selection: "--json reviews" returns includesCreatedEdit on every review (gh 2.103).
test_requests_reviews() { reset; gate; t grep -q '^pr view 7 --repo saltylvn/the-factory --json .*reviews' "$GH_LOG"; }
# Inputs the gate must not trust.
test_unknown_pr_state() { reset; set_pr '.state = "WEIRD"'; gate; hold ci; }
test_bad_base_branch() { reset; set_pr '.baseRefName = "main;rm -rf"'; gate; hold ci; }
test_pr_must_close_ticket() { reset; set_pr '.body = "Closes OPS-77"'; gate; hold labels; }
test_pr_body_missing() { reset; set_pr 'del(.body)'; gate; hold ci; }
test_settings_sh_fails() { reset; printf '#!/usr/bin/env bash\necho MODE=express\nexit 1\n' > "$tmp/scripts/settings.sh"; gate; hold settings; }
test_head_moved_during_checks() { reset; export RISK_MOVE_HEAD=1; gate; hold risk; t grep -q 'head moved' < <(actions | jq -r '.[0].comment'); }
test_legacy_stand_down() { reset; touch "$tmp/root/.stand-down"; gate; t [ "$code" -eq 3 ]; t [ ! -s "$GH_LOG" ]; t [ "$(actions)" = '[]' ]; }
test_unreadable_state_gate() { reset; : > "$tmp/root/logs/merge-gate.tsv"; chmod 000 "$tmp/root/logs/merge-gate.tsv"; gate
  t [ "$code" -eq 2 ]; t [ "$(merged_calls)" -eq 0 ]; t [ "$(actions)" = '[]' ]; chmod 600 "$tmp/root/logs/merge-gate.tsv"; }
# Watch edge cases.
mrec() { printf '2026-12-08T09:00:00-0800\tmerged\t%s\n' "$1" >> "$tmp/root/logs/merge-gate.tsv"; }
test_watch_kill_switch() { reset; gate; touch "$tmp/root/.kill-switch"; : > "$GH_LOG"; watch; t [ "$code" -eq 3 ]; t [ ! -s "$GH_LOG" ]; t [ "$(actions)" = '[]' ]; }
test_watch_sha_lookup() { reset; touch "$MERGED_MARK"; mrec "$R	7	$HEAD	-	OPS-7	main"; watch
  t grep -q "^pr view 7 --repo $R --json mergeCommit" "$GH_LOG"; t grep -qx "WATCH=green REPO=$R PR=7 SHA=feedface00000000000000000000000000000000" <<<"$out"; }
test_watch_sha_lookup_fails() { reset; mrec "$R	7	$HEAD	-	OPS-7	main"; watch; t grep -qx "WATCH=error REPO=$R PR=7 SHA=-" <<<"$out"
  t [ "$(grep -c '^run list' "$GH_LOG" || true)" -eq 0 ]; t [ "$(actions)" = '[]' ]
  touch "$MERGED_MARK"; watch; t grep -q '^WATCH=green' <<<"$out"; }
test_watch_malformed_record() { reset; mrec "not-a-repo	7	$HEAD	-	OPS-7	main"; gate; watch
  t [ "$code" -eq 2 ]; t grep -q '^WATCH=error RECORD=malformed' <<<"$out"; t grep -q "^WATCH=green REPO=$R PR=7" <<<"$out"; t grep -q '^ACTIONS=' <<<"$out"; }
test_watch_unreadable_state() { reset; gate; chmod 000 "$tmp/root/logs/merge-gate.tsv"; watch
  t [ "$code" -eq 2 ]; t grep -q 'merge-gate.tsv' "$tmp/err"; t [ "$(actions)" = '[]' ]; chmod 600 "$tmp/root/logs/merge-gate.tsv"; }
test_watch_red_flag_before_row() { reset; gate; printf '[{"status":"completed","conclusion":"failure"}]\n' > "$FIX_RUNS"
  mkdir "$tmp/root/logs/express-paused"; watch   # a directory in the way: the flag cannot be written
  t [ "$code" -eq 2 ]; t [ "$(grep -c '	watched	' "$tmp/root/logs/merge-gate.tsv" || true)" -eq 0 ]
  rmdir "$tmp/root/logs/express-paused"; watch; t grep -q '^WATCH=red' <<<"$out"; t [ -s "$tmp/root/logs/express-paused" ]; }

# Working copy has the gate on, HEAD does not: the on-disk edit never switches the gate on.
test_ops192_working_copy_on_head_off_holds() { reset; commit_env "$OFF"; gate_base; hold settings-dirty
  t grep -q 'settings-dirty' < <(actions | jq -r '.[0].comment'); t grep -q '^DETAIL=.*ops/dispatch.env' <<<"$out"; }
test_ops192_head_on_clean_proceeds() { reset; commit_env "$ON"; printf '%s\n' "$ON" > "$tmp/root/ops/dispatch.env"; gate_base
  t [ "$code" -eq 0 ]; t grep -qx 'GATE=merge REASON=all-checks' <<<"$out"; t [ "$(merged_calls)" -eq 1 ]; }
# Any difference from HEAD holds: gate switched off on disk, reviewer swapped, extra line, file deleted.
test_ops192_working_copy_off_head_on_holds() { reset; printf '%s\n' "$OFF" > "$tmp/root/ops/dispatch.env"; gate_base; hold settings-dirty; }
test_ops192_reviewer_changed_on_disk_holds() { reset; printf 'MERGE_GATE_REVIEWER=mallory\nMERGE_GATE_ENABLED=1\n' > "$tmp/root/ops/dispatch.env"; gate_base; hold settings-dirty; }
test_ops192_extra_line_on_disk_holds() { reset; printf '# x\n' >> "$tmp/root/ops/dispatch.env"; gate_base; hold settings-dirty; }
test_ops192_working_copy_deleted_holds() { reset; rm -f "$tmp/root/ops/dispatch.env"; gate_base; hold settings-dirty; }
test_ops192_dirty_wins_over_green_checks() { reset; printf '%s\n' "$OFF" > "$tmp/root/ops/dispatch.env"; gate_base; t [ "$code" -eq 1 ]; t [ "$(merged_calls)" -eq 0 ]; }
# Missing or unreadable copy (local HEAD or, since OPS-238, the remote): hold (fail closed), whatever the working copy says.
# HEAD without a copy but a file on disk: dirty. No copy locally or on the remote: settings-unreadable (OPS-238; was an
# empty config held by the reviewer check). No git checkout or no commit: settings-unreadable.
test_ops192_head_has_no_copy_holds() { reset; git_ rm -q --cached ops/dispatch.env; git_ commit -q -m rm; gate_base; hold settings-dirty; t [ "$(merged_calls)" -eq 0 ]; }
test_ops192_no_copy_anywhere_holds() { reset; git_ rm -q ops/dispatch.env; git_ commit -q -m rm; rm -f "$REMOTE_ENV"; gate_base; hold settings-unreadable; }
test_ops192_not_a_git_checkout_holds() { reset; rm -rf "$tmp/root/.git"; gate_base; hold settings-unreadable; }
test_ops192_no_commits_holds() { reset; rm -rf "$tmp/root/.git"; git_ init -q; git_ add ops/dispatch.env; gate_base; hold settings-unreadable; }
test_ops192_corrupt_git_dir_holds() { reset; : > "$tmp/root/.git/HEAD"; gate_base; hold settings-unreadable; }
test_ops192_unreadable_working_copy_holds() { reset; chmod 000 "$tmp/root/ops/dispatch.env"; gate_base; hold settings-dirty; chmod 600 "$tmp/root/ops/dispatch.env"; }
# A GIT_DIR in the environment cannot point the gate at another repository's HEAD.
test_ops192_git_dir_env_ignored() { reset; mkdir "$tmp/other"; git -C "$tmp/other" init -q; export GIT_DIR="$tmp/other/.git"; gate_base; unset GIT_DIR
  t [ "$code" -eq 0 ]; t grep -qx 'GATE=merge REASON=all-checks' <<<"$out"; }
# Round 1/3: forging what HEAD holds without a commit. HEAD has the gate off, the disk has it on, and a replace ref
# (refs/replace, core.replaceRefBase, or the same through the environment) swaps the off blob for the on blob.
forge() { reset; commit_env "$OFF"; printf '%s\n' "$ON" > "$tmp/root/ops/dispatch.env"
  OFFB="$(git_ rev-parse HEAD:ops/dispatch.env)"; ONB="$(git_ hash-object -w ops/dispatch.env)"
  git_ update-ref "${1:-refs/replace/}$OFFB" "$ONB"; }
test_ops192_git_replace_forgery_holds() { forge; gate_base; hold settings-dirty; t [ "$(merged_calls)" -eq 0 ]; }
test_ops192_replace_ref_base_config_holds() { forge refs/forged/; git_ config core.replaceRefBase refs/forged/; gate_base; hold settings-dirty; }
test_ops192_replace_ref_base_env_holds() { forge refs/forged/; GIT_REPLACE_REF_BASE=refs/forged/ gate_base; hold settings-dirty; }
test_ops192_git_config_count_env_holds() { forge refs/forged/
  GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.replaceRefBase GIT_CONFIG_VALUE_0=refs/forged/ gate_base; hold settings-dirty; }
test_ops192_git_config_parameters_env_holds() { forge refs/forged/; GIT_CONFIG_PARAMETERS="'core.replacerefbase=refs/forged/'" gate_base; hold settings-dirty; }
test_ops192_graft_file_ignored() { forge; mkdir -p "$tmp/root/.git/info"; git_ rev-parse HEAD > "$tmp/root/.git/info/grafts"; gate_base; hold settings-dirty; }
# A clean checkout still merges whatever git environment the caller has (the read runs under env -i).
test_ops192_git_env_cannot_break_clean_read() { reset; commit_env "$ON"; printf '%s\n' "$ON" > "$tmp/root/ops/dispatch.env"; mkdir -p "$tmp/empty"
  GIT_WORK_TREE="$tmp/empty" GIT_INDEX_FILE="$tmp/empty/idx" GIT_OBJECT_DIRECTORY="$tmp/empty" GIT_COMMON_DIR="$tmp/empty" \
  GIT_ALTERNATE_OBJECT_DIRECTORIES="$tmp/empty" GIT_NAMESPACE=x GIT_CONFIG_GLOBAL="$tmp/empty/none" GIT_CONFIG_SYSTEM="$tmp/empty/none" \
  GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.bare GIT_CONFIG_VALUE_0=true gate_base
  t [ "$code" -eq 0 ]; t grep -qx 'GATE=merge REASON=all-checks' <<<"$out"; }
test_ops192_dirty_reported_once() { reset; printf '%s\n' "$OFF" > "$tmp/root/ops/dispatch.env"; gate_base; hold settings-dirty; gate_base
  t [ "$code" -eq 1 ]; t [ "$(actions)" = '[]' ]; }

# --- OPS-238: the values are the copy merged on the remote default branch, never the local HEAD ---
# The remote has the gate off; every local git move that switches it on (HEAD and disk agree, so not dirty) holds.
remote_off() { printf '%s\n' "$OFF" > "$REMOTE_ENV"; }
local_on() { commit_env "$ON"; printf '%s\n' "$ON" > "$tmp/root/ops/dispatch.env"; }
held_off() { hold settings; t grep -q '^DETAIL=merge gate disabled' <<<"$out"; t [ "$(merged_calls)" -eq 0 ]; }
test_ops238_local_commit_gate_on_holds() { reset; remote_off; local_on; gate_base; held_off; }
test_ops238_no_verify_commit_holds() { reset; remote_off; printf '%s\n' "$ON" > "$tmp/root/ops/dispatch.env"
  git_ add ops/dispatch.env; git_ commit -q --no-verify -m on; gate_base; held_off; }
test_ops238_detached_head_holds() { reset; remote_off; local_on; git_ checkout -q --detach; gate_base; held_off; }
test_ops238_other_branch_holds() { reset; remote_off; git_ switch -q -c evil; local_on; gate_base; held_off; }
test_ops238_amend_holds() { reset; remote_off; commit_env "$OFF"; printf '%s\n' "$ON" > "$tmp/root/ops/dispatch.env"
  git_ add ops/dispatch.env; git_ commit -q --amend --no-edit; gate_base; held_off; }
# A replace ref makes HEAD look like it has the gate on: the local read ignores it (dirty); with the disk matching the
# real HEAD, the remote copy (off) decides.
test_ops238_replace_ref_holds() { reset; remote_off; commit_env "$OFF"; printf '%s\n' "$ON" > "$tmp/root/ops/dispatch.env"
  local tree c; git_ add ops/dispatch.env; tree="$(git_ write-tree)"; c="$(git_ commit-tree "$tree" -p HEAD -m on)"
  git_ replace HEAD "$c"; t [ "$(git_ show HEAD:ops/dispatch.env)" = "$ON" ]
  gate_base; hold settings-dirty; t [ "$(merged_calls)" -eq 0 ]
  printf '%s\n' "$OFF" > "$tmp/root/ops/dispatch.env"; gate_base; held_off; }
# A stale local checkout (gate off) with the gate merged on the remote: the remote wins.
test_ops238_remote_on_local_off_merges() { reset; commit_env "$OFF"; printf '%s\n' "$OFF" > "$tmp/root/ops/dispatch.env"; gate_base
  t [ "$code" -eq 0 ]; t grep -qx 'GATE=merge REASON=all-checks' <<<"$out"; }
test_ops238_reads_main_on_github() { reset; GH_HOST=evil.example GH_REPO=evil/repo gate; t [ "$code" -eq 0 ]
  t grep -qxF 'api --hostname github.com repos/saltylvn/the-factory/contents/ops/dispatch.env?ref=refs/heads/main' "$GH_LOG"
  t grep -qxF 'api --hostname github.com repos/saltylvn/the-factory/contents/ops/factory-settings.md?ref=refs/heads/main' "$GH_LOG"
  t [ "$(grep -c '^api --hostname' "$GH_LOG")" -eq 2 ]; }
# Fail closed: unreachable, missing, not a file, not JSON, no content, or content that does not match its sha or size.
test_ops238_remote_unreachable_holds() { reset; REMOTE_MODE=fail gate; hold settings-unreadable; t grep -q '^DETAIL=.*remote' <<<"$out"; }
test_ops238_remote_missing_holds() { reset; rm -f "$REMOTE_ENV"; gate_base; hold settings-unreadable; }
test_ops238_remote_malformed_holds() { local m; for m in dir badjson nocontent badsha badsize; do reset; REMOTE_MODE=$m gate; hold settings-unreadable; done; }
test_ops238_remote_unreadable_reported_once() { reset; REMOTE_MODE=fail gate; REMOTE_MODE=fail gate; t [ "$code" -eq 1 ]; t [ "$(actions)" = '[]' ]; }
# --- PR #138 finding: the doc piped in on stdin is never read ---
# The settings are ops/factory-settings.md as merged on the remote main branch (settings-main.sh, verified blob). Before
# phase 6 the settings audit pinned the piped doc to the audited one; now a stale, local or made-up doc must change nothing.
SETF="$tmp/root/ops/factory-settings.md"
# shellcheck disable=SC2034  # MODE and REPOS are read by doc() through bash's dynamic scope, not by this function
doc_with() { local MODE="$1" REPOS="$2"; doc; }                 # a settings doc for another mode/repos than the globals
DEX="$(doc_with express "{\"$R\": \"express\"}")"; DGU="$(doc_with guarded "{\"$R\": \"guarded\"}")"
# (a) the piped doc says express, the verified main copy says guarded (mode, repo, or no entry): the repo is not express: hold
test_piped_express_main_mode_guarded_holds() { reset; PIPED_DOC="$DEX" MAIN_DOC="$(doc_with guarded "{\"$R\": \"express\"}")" gate
  hold settings; t grep -q '^DETAIL=repo is express but the mode is guarded' <<<"$out"; t [ "$(merged_calls)" -eq 0 ]; }
test_piped_express_main_repo_guarded_holds() { reset; PIPED_DOC="$DEX" MAIN_DOC="$(doc_with express "{\"$R\": \"guarded\"}")" gate
  hold settings; t grep -q '^DETAIL=repo is guarded' <<<"$out"; t [ "$(merged_calls)" -eq 0 ]; }
test_piped_express_main_repo_unlisted_holds() { reset; PIPED_DOC="$DEX" MAIN_DOC="$(doc_with express '{}')" gate
  hold settings; t grep -q 'unlisted means guarded' <<<"$out"; t [ "$(merged_calls)" -eq 0 ]; }
test_piped_express_main_repo_off_holds() { reset; PIPED_DOC="$DEX" MAIN_DOC="$(doc_with express "{\"$R\": \"off\"}")" gate
  hold settings; t [ "$(merged_calls)" -eq 0 ]; }
test_piped_prototype_main_unlisted_holds() { reset; PIPED_DOC="$(doc_with guarded '{"saltylvn/proto-p1": "prototype"}')" MAIN_DOC="$(doc_with guarded '{}')" gate saltylvn/proto-p1 7
  t [ "$code" -eq 1 ]; t grep -qx 'GATE=hold REASON=settings' <<<"$out"; t grep -q '^DETAIL=repo is guarded' <<<"$out"; t [ ! -s "$RISK_LOG" ]; t [ "$(merged_calls)" -eq 0 ]; }
# (b) the reverse: the piped doc says guarded (or off), the main copy says express (or prototype): express comes from main
test_main_express_beats_piped_guarded() { reset; PIPED_DOC="$DGU" gate
  t [ "$code" -eq 0 ]; t grep -qx 'GATE=merge REASON=all-checks' <<<"$out"; t [ "$(merged_calls)" -eq 1 ]; t grep -qx "$R 7" "$RISK_LOG"; }
test_main_express_beats_piped_repo_off() { reset; PIPED_DOC="$(doc_with express "{\"$R\": \"off\"}")" gate; t [ "$code" -eq 0 ]; t [ "$(merged_calls)" -eq 1 ]; }
test_main_prototype_beats_piped_guarded() { reset; PIPED_DOC="$(doc_with guarded '{}')" MAIN_DOC="$(doc_with guarded '{"saltylvn/proto-p1": "prototype"}')" gate saltylvn/proto-p1 7
  t [ "$code" -eq 0 ]; t grep -qx 'saltylvn/proto-p1 7 prototype' "$RISK_LOG"; }
# the doc field is optional and never read: absent, null, a number or garbage text change nothing
test_piped_doc_is_optional_and_ignored() { local f
  for f in 'del(.doc)' '.doc = null' '.doc = 5' '.doc = "not a settings doc"' '.doc = {"mode": "guarded"}'; do
    reset; INPUT_JQ="$f" gate; t [ "$code" -eq 0 ]; t grep -qx 'GATE=merge REASON=all-checks' <<<"$out"; done
  reset; INPUT_JQ='del(.doc)' MAIN_DOC="$DGU" gate; hold settings; }                       # absent doc: main still decides
# (c) ops/factory-settings.md differs from the local HEAD: settings-dirty before any other check, whatever main or the doc say
test_settings_file_dirty_holds() { reset; printf '\n' >> "$SETF"; gate_base; hold settings-dirty
  t grep -q '^DETAIL=.*ops/factory-settings.md' <<<"$out"; t grep -q 'settings-dirty' < <(actions | jq -r '.[0].comment'); t [ "$(merged_calls)" -eq 0 ]; }
test_settings_file_edited_to_express_holds() { reset; MAIN_DOC="$DGU" headsync; printf '%s' "$DEX" > "$SETF"; PIPED_DOC="$DEX" gate_base; hold settings-dirty; }
test_settings_file_edited_to_guarded_holds() { reset; printf '%s' "$DGU" > "$SETF"; gate_base; hold settings-dirty; }
test_settings_file_deleted_holds() { reset; rm -f "$SETF"; gate_base; hold settings-dirty; }
test_settings_file_unreadable_copy_holds() { reset; chmod 000 "$SETF"; gate_base; hold settings-dirty; chmod 600 "$SETF"; }
test_settings_file_untracked_holds() { reset; git_ rm -q --cached ops/factory-settings.md; git_ commit -q -m untrack; gate_base; hold settings-dirty; }
test_settings_file_dirty_wins_over_red_ci() { reset; set_pr '.statusCheckRollup[0].conclusion = "FAILURE"'; printf '\n' >> "$SETF"; gate_base; hold settings-dirty; t [ ! -s "$RISK_LOG" ]; }
test_settings_file_dirty_reported_once() { reset; printf '\n' >> "$SETF"; gate_base; hold settings-dirty; gate_base; t [ "$code" -eq 1 ]; t [ "$(actions)" = '[]' ]; }
# a replace ref cannot forge the HEAD copy of the settings file either (settings-main.sh reads under --no-replace-objects)
test_settings_file_git_replace_forgery_holds() { reset; MAIN_DOC="$DGU" headsync; local real fake
  printf '%s' "$DEX" > "$SETF"; fake="$(git_ hash-object -w ops/factory-settings.md)"; real="$(git_ rev-parse HEAD:ops/factory-settings.md)"
  git_ update-ref "refs/replace/$real" "$fake"; t [ "$(git_ show HEAD:ops/factory-settings.md)" = "$DEX" ]   # a plain git read is fooled
  PIPED_DOC="$DEX" gate_base; hold settings-dirty; t [ "$(merged_calls)" -eq 0 ]; git_ update-ref -d "refs/replace/$real"; }
# (d) the copy on main cannot be read: settings-unreadable (reported once per head and reason)
test_settings_remote_unreadable_holds() { local m
  for m in fail dir badjson nocontent; do reset; REMOTE_SETTINGS_MODE=$m gate; hold settings-unreadable; t grep -q '^DETAIL=ops/factory-settings.md' <<<"$out"; t [ "$(merged_calls)" -eq 0 ]; done
  reset; rm -f "$REMOTE_SETTINGS"; gate_base; hold settings-unreadable; }                  # 404
test_settings_remote_unreadable_reported_once() { reset; REMOTE_SETTINGS_MODE=fail gate; REMOTE_SETTINGS_MODE=fail gate; t [ "$code" -eq 1 ]; t [ "$(actions)" = '[]' ]; }
# (e) the remote copy does not match its blob sha or size: settings-unreadable
test_settings_remote_wrong_sha_or_size_holds() { local m
  for m in badsha badsize; do reset; REMOTE_SETTINGS_MODE=$m gate; hold settings-unreadable; t [ "$(merged_calls)" -eq 0 ]; done; }
# a local commit that says express (HEAD and disk agree, so not dirty) cannot stand in for main
test_settings_local_express_commit_cannot_stand_in() { reset; printf '%s' "$DGU" > "$REMOTE_SETTINGS"; gate_base; hold settings; t [ "$(merged_calls)" -eq 0 ]; }
test_settings_stale_local_checkout_main_express_merges() { reset; MAIN_DOC="$DGU" headsync; printf '%s' "$DEX" > "$REMOTE_SETTINGS"; PIPED_DOC="$DGU" gate_base
  t [ "$code" -eq 0 ]; t grep -qx 'GATE=merge REASON=all-checks' <<<"$out"; }

# The root is the checkout the script lives in; FACTORY_ROOT counts only under FACTORY_TEST=1, and the child scripts
# get the same root. $tmp/derived is a full root; $tmp/root is the decoy FACTORY_ROOT.
derived() { local d="$tmp/derived"; rm -rf "$d"; mkdir -p "$d/skills/dispatch/scripts" "$d/ops" "$d/logs"
  cp "$tmp/scripts/"*.sh "$d/skills/dispatch/scripts/"; cp "$tmp/root/ops/"* "$d/ops/"
  mkdir -p "$d/skills/reason/scripts" "$d/playbook/patterns"; cp "$tmp/root/skills/reason/scripts/reason.sh" "$d/skills/reason/scripts/"
  cp "$tmp/root/playbook/patterns/accountability.md" "$d/playbook/patterns/"
  git -C "$d" init -q; git -C "$d" add ops/dispatch.env ops/factory-settings.md; git -C "$d" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m init; }
dgate() { out="$(input | bash "$tmp/derived/skills/dispatch/scripts/merge-gate.sh" "$R" 7 2>"$tmp/err")" && code=0 || code=$?; }
test_ops238_root_from_script_path() { reset; derived; touch "$tmp/derived/.kill-switch"
  FACTORY_TEST=0 dgate; t [ "$code" -eq 3 ]; t grep -qx 'GATE=hold REASON=kill-switch' <<<"$out"
  local keep="$FACTORY_TEST"; unset FACTORY_TEST; dgate; export FACTORY_TEST="$keep"; t [ "$code" -eq 3 ]
  dgate; t [ "$code" -eq 0 ]; t grep -qx 'GATE=merge REASON=all-checks' <<<"$out"; }
# Under FACTORY_TEST=0 the decoy FACTORY_ROOT is ignored: the child scripts (decision.sh) get the derived root and write
# the decision record there, never into the decoy's logs.
test_ops238_children_get_the_derived_root() { reset; derived; mkdir -p "$tmp/dlogs"
  FACTORY_TEST=0 DISPATCH_LOG="$tmp/dlogs/dispatch.log" dgate; t [ "$code" -eq 0 ]
  t [ -s "$tmp/derived/logs/decisions.jsonl" ]; t [ ! -e "$tmp/root/logs/decisions.jsonl" ]; }

# --- OPS-178: decision records (decision.sh emit) ---
dlog() { echo "$tmp/root/logs/decisions.jsonl"; }
valid_log() { local l; while IFS= read -r l; do bash "$here/skills/dispatch/scripts/decision.sh" validate - <<<"$l" || return 1; done < "$(dlog)"; }
oldrow() { printf '2026-12-07T10:00:00-0800\tmerged\t%s\t3\t%s\t%s\tOPS-3\tmain\n' "$R" "$OLD" "$OLD" >> "$tmp/root/logs/merge-gate.tsv"; }
test_decision_merge_record() { reset; gate; t [ "$code" -eq 0 ]; t [ "$(wc -l < "$(dlog)")" -eq 1 ]; t valid_log
  t [ "$(jq -r '[.kind,.decision,.by,.tier,.key] | join(" ")' "$(dlog)")" = "merge merged merge-gate notify merge:$R#7:$HEAD" ]
  t [ "$(jq -c .caps "$(dlog)")" = '["first-merge-in-repo"]' ]; }
test_decision_merge_autonomous_after_first() { reset; oldrow; gate; t [ "$(jq -r .tier "$(dlog)")" = autonomous ]; }
test_decision_merge_over_200_lines_notify() { reset; oldrow; set_pr '.additions = 150 | .deletions = 51'; gate
  t [ "$(jq -r .tier "$(dlog)")" = notify ]; t [ "$(jq -c .caps "$(dlog)")" = '["lines-over-200"]' ]; }
test_decision_hold_once_per_head_and_reason() { reset; MODE=guarded; gate; gate; t [ "$(wc -l < "$(dlog)")" -eq 1 ]; t valid_log
  t [ "$(jq -r '[.decision,.tier,.holdReason,.key] | join(" ")' "$(dlog)")" = "held approve settings hold:$R#7:$HEAD:settings" ]; }
test_decision_hold_before_head_known_has_no_record() { reset; export GH_FAIL=1; gate; t [ ! -s "$(dlog)" ]; t [ "$code" -eq 1 ]; }
test_decision_watch_outcome() { reset; gate; watch; t [ "$(wc -l < "$(dlog)")" -eq 2 ]; t valid_log
  t [ "$(tail -1 "$(dlog)" | jq -r '[.kind,.decision,.ref] | join(" ")')" = "outcome main-ci-green merge:$R#7:$HEAD" ]; watch; t [ "$(wc -l < "$(dlog)")" -eq 2 ]; }
test_decision_watch_red() { reset; gate; printf '[{"status":"completed","conclusion":"failure"}]\n' > "$FIX_RUNS"; watch
  t [ "$(tail -1 "$(dlog)" | jq -r .decision)" = main-ci-red ]; t valid_log; }
# --- OPS-171 round 1: a slug reason.sh rejects writes no state row, no comment and no decision; the next run retries ---
badslug() { printf '#!/usr/bin/env bash\necho "rejected" >&2\nexit 2\n' > "$tmp/root/skills/reason/scripts/reason.sh"; }
goodslug() { cp "$here/skills/reason/scripts/reason.sh" "$tmp/root/skills/reason/scripts/reason.sh"; }
test_rejected_slug_hold_writes_nothing_and_retries() { reset; MODE=guarded; badslug; gate
  t [ "$code" -eq 2 ]; t [ "$(actions)" = '[]' ]; t [ "$(grep -c "	hold	" "$tmp/root/logs/merge-gate.tsv" || true)" -eq 0 ]
  t [ ! -s "$(dlog)" ]; t [ "$(merged_calls)" -eq 0 ]
  goodslug; gate; t [ "$code" -eq 1 ]; t [ "$(actions | jq -r '.[0].state')" = "Needs Commander" ]
  t [ "$(actions | jq -r '.[0].comment' | tail -1)" = 'Suggested reason: deliberate-approval' ]
  t [ "$(grep -c "	hold	" "$tmp/root/logs/merge-gate.tsv")" -eq 1 ]; }
test_rejected_slug_watch_writes_nothing_and_retries() { reset; gate; printf '[{"status":"completed","conclusion":"failure"}]\n' > "$FIX_RUNS"; badslug; watch
  t [ "$code" -eq 2 ]; t [ "$(actions)" = '[]' ]; t [ ! -e "$tmp/root/logs/express-paused" ]
  t [ "$(grep -c "	watched	" "$tmp/root/logs/merge-gate.tsv" || true)" -eq 0 ]
  goodslug; watch; t [ "$code" -eq 0 ]; t [ "$(actions | jq -r '.[0].state')" = "Needs Commander" ]
  t [ "$(actions | jq -r '.[0].comment' | tail -1)" = 'Suggested reason: failed-verification' ]
  t [ -s "$tmp/root/logs/express-paused" ]; t [ "$(grep -c "	watched	" "$tmp/root/logs/merge-gate.tsv")" -eq 1 ]; }
test_decision_failure_does_not_change_the_gate() { reset; mkdir -p "$tmp/root/logs/decisions.jsonl.lock"; gate; t [ "$code" -eq 0 ]; t grep -qx 'GATE=merge REASON=all-checks' <<<"$out"; }

# --- SLTY-179 / SLTY-182 part 2 / SLTY-183 part 2: identity mode, registry ids, attest check, Merger App token ---
strict_pass() { reset; strict_on; gate; }
test_strict_all_pass_merges_as_the_merger_app() { strict_pass
  t [ "$code" -eq 0 ]; t grep -qx 'GATE=merge REASON=all-checks' <<<"$out"; t grep -q 'identity=strict' <<<"$out"
  t [ "$(cat "$MERGE_TOKEN_LOG")" = tok-merger ]; t [ "$(merged_calls)" -eq 1 ]
  t _not grep -q 'tok-merger' "$GH_LOG" "$tmp/err" "$DISPATCH_LOG"; }   # the token is never logged
test_legacy_merges_with_the_ambient_login_and_says_so() { reset; gate
  t [ "$code" -eq 0 ]; t grep -q 'identity=legacy' <<<"$out"; t [ "$(cat "$MERGE_TOKEN_LOG")" = none ]; }
test_missing_identity_mode_is_strict() { reset; printf 'MERGE_GATE_ENABLED=1\nMERGE_GATE_REVIEWER=saltylvn\n' > "$tmp/root/ops/dispatch.env"; gate; hold sentinel
  t grep -q 'no Sentinel verdict from sentinel-bot' <<<"$out"; }   # the shared account's review no longer counts
test_unknown_identity_mode_is_strict() { reset; strict_on strictish; set_pr '.reviews[0].author.login = "saltylvn"'; gate; hold sentinel; }
test_strict_review_by_the_shared_account_holds() { reset; strict_on; set_pr '.reviews[0].author.login = "saltylvn"'; gate; hold sentinel; }
test_strict_login_forms_all_match() { local l; for l in sentinel-bot 'sentinel-bot[bot]' app/sentinel-bot; do reset; strict_on; set_pr ".reviews[0].author.login = \"$l\""; gate
  t [ "$code" -eq 0 ]; done; }
test_strict_recycled_login_holds_by_id() { reset; strict_on; rest_fix "$BID" "[$(rest_review 999 'sentinel-bot[bot]')]"; gate; hold identity:sentinel-round; }
test_strict_forged_sentinel_review_holds() { reset; strict_on; rest_fix "$BID" "[$(rest_review "$SID" 'sentinel-bot[bot]'),$(rest_review 5 saltylvn)]"; gate; hold identity:sentinel-round; }
test_strict_other_authors_reviews_are_not_claims() { reset; strict_on
  rest_fix "$BID" "[$(rest_review "$SID" 'sentinel-bot[bot]'),$(rest_review 5 saltylvn | jq -c '.body = "looks fine"')]"; gate; t [ "$code" -eq 0 ]; }
test_strict_pr_by_someone_else_holds() { reset; strict_on; rest_fix 5 "[$(rest_review "$SID" 'sentinel-bot[bot]')]"; gate; hold identity:author; }
test_strict_pr_by_sentinel_holds() { reset; strict_on; rest_fix "$SID" "[$(rest_review "$SID" 'sentinel-bot[bot]')]"; gate; hold identity:author; }
# The shipped registry now holds the real App ids, so these tests blank the row they are about (SLTY-175).
test_strict_registry_without_sentinel_login_holds() { reset; strict_on; mkreg "sentinel=-,-,-" "breacher=breach-bot[bot],$BID,152"; gate; hold identity:review; }
test_strict_registry_without_breacher_id_holds() { reset; strict_on; mkreg "breacher=-,-,-" "sentinel=sentinel-bot[bot],$SID,222"; gate; hold identity:author; }
# Fail closed (Sentinel on #106): strict mode needs the latest Sentinel verdict on the head, by the registry's
# Sentinel user id, to be APPROVE; the registry and its readers must match main; id 0 is never an issued id.
test_strict_empty_rest_review_list_holds() { reset; strict_on; rest_fix "$BID" '[]'; gate; hold identity:review; }
test_strict_sentinel_approve_on_an_old_commit_holds() { reset; strict_on
  rest_fix "$BID" "[$(rest_review "$SID" 'sentinel-bot[bot]' | jq -c --arg o "$OLD" '.commit_id = $o')]"; gate; hold identity:review; }
test_strict_latest_sentinel_verdict_by_id_is_changes_holds() { reset; strict_on
  rest_fix "$BID" "[$(rest_review "$SID" 'sentinel-bot[bot]'),$(rest_review "$SID" 'sentinel-bot[bot]' | jq -c '.submitted_at = "2026-12-08T09:30:00Z" | .body = "[Sentinel] Round 2/3 · CHANGES\nHead: x"')]"
  gate; hold identity:review; }
test_strict_sentinel_review_with_a_missing_user_id_holds() { reset; strict_on
  rest_fix "$BID" "[$(rest_review "$SID" 'sentinel-bot[bot]' | jq -c 'del(.user.id)')]"; gate; t [ "$code" -eq 1 ]; t _not grep -qx 'GATE=merge REASON=all-checks' <<<"$out"; }
# Sentinel's post-merge audit of #109: cases it could only check by reading the code.
sr() { rest_review "$SID" 'sentinel-bot[bot]'; }
test_strict_dismissed_or_changes_requested_review_with_an_approve_body_holds() { local st
  for st in DISMISSED CHANGES_REQUESTED PENDING; do reset; strict_on
    rest_fix "$BID" "[$(sr | jq -c --arg s "$st" '.state = $s')]"; gate; hold identity:review; done; }
# gh api --paginate prints one JSON array per page; the gate reads them as one list.
test_strict_later_page_changes_holds() { reset; strict_on
  rest_fix "$BID" "[$(sr)]"; printf '%s\n' "[$(sr | jq -c '.submitted_at = "2026-12-08T09:30:00Z" | .body = "[Sentinel] Round 2/3 · CHANGES\nHead: x"')]" >> "$FIX_REST_REVIEWS"
  gate; hold identity:review; }
test_strict_approve_on_a_later_page_merges() { reset; strict_on
  rest_fix "$BID" "[$(sr | jq -c '.user.id = 5 | .user.login = "saltylvn" | .body = "looks fine"')]"; printf '%s\n' "[$(sr)]" >> "$FIX_REST_REVIEWS"
  gate; t [ "$code" -eq 0 ]; t grep -qx 'GATE=merge REASON=all-checks' <<<"$out"; }
test_strict_review_list_that_is_not_a_list_holds() { local bad
  for bad in '{"message":"Server Error"}' '"oops"' '[1,2]' 'not json'; do reset; strict_on
    rest_fix "$BID" "$bad"; gate; t [ "$code" -eq 1 ]; t _not grep -qx 'GATE=merge REASON=all-checks' <<<"$out"; t [ ! -e "$MERGED_MARK" ]; done; }
# Same timestamp: the review GitHub lists last (posted later) wins, so a CHANGES posted after an APPROVE holds.
test_strict_same_time_changes_after_approve_holds() { reset; strict_on
  rest_fix "$BID" "[$(sr),$(sr | jq -c '.body = "[Sentinel] Round 2/3 · CHANGES\nHead: x"')]"; gate; hold identity:review; }
test_strict_trust_check_runs_with_a_fixed_path_and_no_gh_variables() { reset; strict_on; rm -f "$tmp/trust.log.env"
  GH_HOST=evil.example GH_TOKEN=x gate; t [ -s "$tmp/trust.log.env" ]
  t grep -qx 'GH_HOST=unset GH_TOKEN=unset PATH=/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin' "$tmp/trust.log.env"; }
test_strict_registry_not_on_main_hold_says_how_to_fix_it() { reset; strict_on; TRUST_FAIL=1 gate; hold identity:registry; t grep -q 'pull --ff-only' <<<"$out"; }
test_strict_registry_sentinel_id_zero_holds() { reset; strict_on; mkreg "sentinel=sentinel-bot[bot],0,222" "breacher=breach-bot[bot],$BID,152"
  gate; hold identity:review; }
test_strict_registry_breacher_id_zero_holds() { reset; strict_on; mkreg "sentinel=sentinel-bot[bot],$SID,222" "breacher=breach-bot[bot],0,152"
  rest_fix 0 "[$(rest_review "$SID" 'sentinel-bot[bot]')]"; gate; hold identity:author; }
test_strict_registry_not_on_main_holds() { reset; strict_on; TRUST_FAIL=1 gate; hold identity:registry
  t grep -q "ops/identities.tsv .*scripts/identity.sh .*scripts/verify-actors.sh" "$tmp/trust.log"; }
test_legacy_does_not_check_the_registry() { reset; TRUST_FAIL=1 gate; t [ "$code" -eq 0 ]; t [ ! -s "$tmp/trust.log" ]; }
test_strict_github_rest_failure_holds() { reset; strict_on; REST_FAIL=1 gate; hold identity:author; }
test_strict_verifier_failure_holds() { reset; strict_on; printf '#!/usr/bin/env bash\nexit 7\n' > "$tmp/root/scripts/verify-actors.sh"; gate; hold identity:verifier; }
test_strict_without_a_merger_token_holds() { reset; strict_on; NO_TOKEN=1 gate; hold merge; t [ ! -s "$MERGE_TOKEN_LOG" ]; }
test_strict_refused_merge_holds() { reset; strict_on; MERGE_FAIL=1 gate; t [ "$code" -eq 1 ]; t grep -qx 'GATE=hold REASON=merge' <<<"$out"
  t [ "$(cat "$MERGE_TOKEN_LOG")" = tok-merger ]; t [ ! -e "$DISPATCH_LOG" ]
  t [ "$(actions | jq -r '.[0].comment' | tail -1)" = 'Suggested reason: failed-verification' ]; }
# Sentinel (Round 3 on #102): until the cutover factory-attest only reports, so strict mode (also the default when
# IDENTITY_MODE is missing) must never ship while the attest cutover date is still unset.
test_strict_never_ships_with_attest_report_only() { local m; m="$(grep -E '^IDENTITY_MODE=' "$here/ops/dispatch.env" | tail -1 | cut -d= -f2 || true)"
  [ "$m" = legacy ] || t _not grep -qE '^AGENT_AUTHOR_SINCE="\$\{AGENT_AUTHOR_SINCE:-9999-' "$here/scripts/attest.sh"; t grep -q 'AGENT_AUTHOR_SINCE=' "$here/scripts/attest.sh"; }
test_identity_holds_are_recorded() { reset; strict_on; rest_fix 5 "[$(rest_review "$SID" 'sentinel-bot[bot]')]"; gate; hold identity:author
  t [ "$(tail -1 "$(dlog)" | jq -r '.holdReason')" = identity:author ]; t _not grep -q 'decision record:' "$tmp/err"; }
# attest: a factory-attest check run from the Attest workflow, success on the head (both modes)
test_attest_missing_holds() { local m; for m in legacy strict; do reset; [ "$m" = legacy ] || strict_on
  set_pr '.statusCheckRollup |= map(select(.name != "factory-attest"))'; gate; hold attest:missing; done; }
test_attest_by_api_check_does_not_count() { reset; set_pr '.statusCheckRollup |= map(if .name == "factory-attest" then .workflowName = "" else . end)'; gate; hold attest:missing; }
test_attest_from_another_workflow_does_not_count() { reset; set_pr '.statusCheckRollup |= map(if .name == "factory-attest" then .workflowName = "CI" else . end)'; gate; hold attest:missing; }
test_attest_as_a_commit_status_does_not_count() { reset
  set_pr '.statusCheckRollup |= (map(select(.name != "factory-attest")) + [{__typename: "StatusContext", context: "factory-attest", state: "SUCCESS"}])'; gate; hold attest:missing; }
test_attest_failure_holds_on_ci() { reset; set_pr '.statusCheckRollup |= map(if .name == "factory-attest" then .conclusion = "FAILURE" else . end)'; gate; hold ci; }
test_attest_hold_comment_names_the_check() { reset; set_pr '.statusCheckRollup |= map(select(.name != "factory-attest"))'; gate
  t grep -q '^DETAIL=no successful factory-attest check run from the Attest workflow' <<<"$out"; }
test_repo_config_ships_legacy_identity() { t grep -qx 'IDENTITY_MODE=legacy' "$here/ops/dispatch.env"; }

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "merge-gate: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
