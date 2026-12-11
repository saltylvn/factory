#!/usr/bin/env bash
# Tests for the agent registry columns of ops/identities.tsv and `identity.sh registry ...` (OPS-196).
# Throwaway factory root, no network, no secrets: fake secret-looking values are short and never real.
set -euo pipefail
unset BASH_ENV ENV; export -n PS4 2>/dev/null || true
here="$(cd "$(dirname "$0")/.." && pwd)"
export FACTORY_TESTING=1
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
code_of() { set +e; "$@" >/dev/null 2>&1; local c=$?; set -e; echo "$c"; }
real="$here/ops/identities.tsv"; id="$here/scripts/identity.sh"
root="$tmp/root"; mkdir -p "$root/ops"; f="$root/ops/identities.tsv"
reg() { bash "$id" registry "$@"; }
# setf <role key> <column number> <value> : rewrite one field of the shipped registry into the fixture
setf() { awk -F'\t' -v OFS='\t' -v r="$1" -v c="$2" -v v="$3" '$1 == r && !/^#/ { $c = v } { print }' "$real" > "$f"; }
# bad : validate, get and resolve must all fail closed (exit 3) on the current fixture
bad() {
  t [ "$(code_of reg validate)" -eq 3 ]
  t [ "$(code_of reg get build model)" -eq 3 ]
  t [ "$(code_of reg resolve Planner 2026-01-01T00:00:00Z)" -eq 3 ]
}

# ---- the shipped file
export FACTORY_ROOT="$here"
t [ "$(code_of reg validate)" -eq 0 ]
t [ "$(code_of bash "$id" validate)" -eq 0 ]                       # the OPS-176 command still works
t [ "$(awk -F'\t' '!/^#/ && NF { n++ } END { print n }' "$real")" -eq 11 ]
t grep -q '^# Columns.* role_id display_name kind stage model escalate_model skills reports_to tools_profile aliases' "$real"
for r in plan research commander build build-team review review-team merge report complete dispatch; do
  t [ "$(reg get "$r" role_id)" = "$r" ]                           # all 11 role ids, looked up by id
done
# Models follow the Commander's order of 2026-12-09.
for p in review=opus review-team=sonnet build=sonnet build-team=sonnet plan=opus research=haiku report=haiku complete=haiku; do
  t [ "$(reg get "${p%%=*}" model)" = "${p#*=}" ]
done
t [ "$(reg get build escalate_model)" = "opus" ]
t [ "$(reg get breacher role_id)" = "build" ]                      # legacy row key still works
t [ "$(reg get sentinel model)" = "opus" ]
# The legacy commands match the row key only: a role id is not a second name for app-token.sh and friends.
t [ "$(bash "$id" get breacher role_id)" = "build" ]
for r in build review plan research merge report; do t [ "$(code_of bash "$id" get "$r" github_app_id)" -eq 1 ]; done
t [ "$(code_of bash "$id" get build github_login)" -eq 1 ]   # a role id is not a row key
t [ "$(reg get build github_app_id)" = "6107122" ]                  # registry get accepts both (build = breacher)
t [ "$(reg get breacher github_app_id)" = "6107122" ]
t [ "$(code_of reg resolve Planner 2026-02-30T00:00:00Z)" -eq 2 ]  # not a real date
t [ "$(code_of reg resolve Planner 2026-13-01T00:00:00Z)" -eq 2 ]
t [ "$(code_of reg resolve Planner 2026-12-09T24:00:00Z)" -eq 2 ]
t [ "$(code_of reg resolve Planner 2028-02-29T00:00:00Z)" -eq 0 ]  # leap day is real
t [ "$(reg get build github_app_id)" = "6107122" ]                  # the role id and the row key read the same row
t [ "$(code_of reg get review linear_app_user_id)" -eq 2 ]      # the Linear column is gone: an unknown field
t [ "$(reg get plan github_app_id)" = "-" ]                    # no GitHub App for the planner yet
t [ "$(reg get commander kind)" = "human" ]
t [ "$(reg get merge kind)" = "script" ]
t [ "$(reg get research reports_to)" = "plan" ]
t [ "$(code_of reg get nobody model)" -eq 1 ]
t [ "$(code_of reg get build nofield)" -eq 2 ]
t [ "$(code_of reg get build)" -eq 2 ]
t [ "$(code_of reg frobnicate)" -eq 2 ]
# The cutover timestamp is one value, used by every Overwatch alias.
cut="$(awk -F'\t' '!/^#/ { n = split($14, a, ","); for (i = 1; i <= n; i++) if (a[i] ~ /^Overwatch@/) { sub(/^Overwatch@/, "", a[i]); m = split(a[i], b, /\.\./); for (j = 1; j <= m; j++) if (b[j] != "-") print b[j] } }' "$real" | sort -u)"
t [ "$(printf '%s\n' "$cut" | wc -l | tr -d ' ')" -eq 1 ]
t [ -n "$cut" ]
# resolve: alias table with validity windows. Before the cutover Overwatch is report and dispatch.
t [ "$(reg resolve Planner 2026-12-09T00:00:00Z)" = "plan" ]
t [ "$(reg resolve Breacher 2030-01-01T00:00:00Z)" = "build" ]
t [ "$(reg resolve Sentinel 2026-12-09T00:00:00Z)" = "review" ]
t [ "$(reg resolve Recon 2026-12-09T00:00:00Z)" = "research" ]
t [ "$(reg resolve Debrief 2026-12-09T00:00:00Z | paste -sd, -)" = "report,complete" ]
t [ "$(reg resolve Overwatch 2000-01-01T00:00:00Z | paste -sd, -)" = "report,dispatch" ]
t [ "$(code_of reg resolve Nobody 2026-12-09T00:00:00Z)" -eq 1 ]
t [ "$(code_of reg resolve Planner yesterday)" -eq 2 ]
t [ "$(code_of reg resolve Planner)" -eq 2 ]

# ---- fixture: the cutover boundary (from inclusive, to exclusive)
export FACTORY_ROOT="$root"
c="2027-01-01T00:00:00Z"
sed "s/9999-12-31T00:00:00Z/$c/g" "$real" > "$f"
t [ "$(code_of reg validate)" -eq 0 ]
t [ "$(reg resolve Overwatch 2026-12-31T23:59:59Z | paste -sd, -)" = "report,dispatch" ]
t [ "$(reg resolve Overwatch "$c")" = "review" ]
t [ "$(reg resolve Overwatch 2028-01-01T00:00:00Z)" = "review" ]
t [ "$(reg resolve Sentinel 2028-01-01T00:00:00Z)" = "review" ]    # accepted forever
# two different cutover values are rejected
awk '!/^#/ && !d && sub(/9999-12-31T00:00:00Z/, "2027-02-02T00:00:00Z") { d = 1 } { print }' "$real" > "$f"; bad

# ---- fail closed
cp "$real" "$f"; t [ "$(code_of reg validate)" -eq 0 ]
rm -f "$f"; bad                                                   # missing file
: > "$f"; bad                                                     # empty file
setf recon 5 build; bad                                           # duplicate role id
setf recon 5 Bad_Id; bad                                          # malformed role id
setf recon 5 ghost; bad                                           # role id outside the 11
setf recon 5 ""; bad                                              # missing role id
setf recon 5 "-"; bad
awk -F'\t' '$1 != "recon"' "$real" > "$f"; bad                    # a role row missing
setf recon 7 robot; bad                                           # unknown kind
setf recon 8 midnight; bad                                        # unknown stage
setf recon 9 gpt; bad                                            # model outside opus|sonnet|haiku|-
setf recon 9 Opus; bad                                           # case matters
setf recon 10 gpt; bad                                            # escalate_model outside the set
setf recon 12 ghost; bad                                          # reports_to is not a role id
setf recon 12 research; bad                                       # reports to itself
setf planner 12 research; bad                                     # reporting cycle (research reports to plan)
setf recon 11 "a b"; bad                                          # whitespace in skills
setf recon 11 "Bad_Skill"; bad                                    # malformed skill name
setf recon 13 "Bad Profile"; bad
setf recon 14 "Recon"; bad                                        # alias without @window
setf recon 14 "Recon@2026-01-01..-"; bad                          # malformed time
setf recon 14 "Recon@2027-01-01T00:00:00Z..2026-01-01T00:00:00Z"; bad   # window ends before it starts
setf recon 14 "Recon@-..-,"; bad                                  # trailing comma
setf recon 14 "Recon@2026-02-30T00:00:00Z..-"; bad               # not a real date
setf recon 14 "Recon@-..2026-12-09T25:00:00Z"; bad
setf recon 6 "Recon  Agent"; bad                                 # double space in display name
setf recon 6 " Recon"; bad
# secret-looking values, in any column
setf recon 14 "ghp_abc@-..-"; bad
setf recon 11 "key.pem"; bad
setf recon 13 "sk-abc"; bad
setf recon 6 "lin_api_abc"; bad
setf recon 11 "secret"; bad
setf recon 13 "BEGIN"; bad
setf recon 11 "$(printf 'a%.0s' $(seq 1 40))"; bad               # long opaque string
setf recon 14 "Recon@-..-,Key@-..-,github_pat_x@-..-"; bad
# a row with the wrong number of columns
awk -F'\t' -v OFS='\t' '$1 == "recon" && !/^#/ { print $0, "-"; next } { print }' "$real" > "$f"; bad
awk -F'\t' -v OFS='\t' '$1 == "recon" && !/^#/ { NF = 13 } { print }' "$real" > "$f"; bad
# a NUL byte, CR
{ cat "$real"; printf 'x\0y\n'; } > "$f"; bad
sed "s/\$/\r/" "$real" > "$f"; bad

echo "registry: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
