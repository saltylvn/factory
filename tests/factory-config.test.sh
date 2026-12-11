#!/usr/bin/env bash
# Tests for scripts/factory-config.sh (validate, get, drift) against the real factory file and mutated copies.
# Usage: bash tests/factory-config.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
fc="$here/scripts/factory-config.sh"
real="$here/ops/factory.json"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
# shellcheck disable=SC2053  # the pattern is meant to glob
m() { [[ "$1" == $2 ]]; }   # glob match: m "$text" "*pattern*"
nm() { ! m "$1" "$2"; }
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }

# mut <jq filter>: writes a mutated copy of the real file to $tmp/m.json
mut() { jq "$1" "$real" > "$tmp/m.json"; }
# bad <jq filter> <path expected in the message>: validate exits 2 and names the path
bad() {
  mut "$1"; local rc=0 out
  out="$(bash "$fc" validate "$tmp/m.json" 2>&1)" || rc=$?
  [ "$rc" -eq 2 ] && [[ "$out" == *"$2"* ]] || { echo "  rc=$rc out=$out (wanted 2 naming $2)"; return 1; }
}

test_real_file_valid()     { t bash "$fc" validate "$real" >/dev/null; }
test_default_file_valid()  { t env FACTORY_ROOT="$here" bash "$fc" validate >/dev/null; }
test_missing_file()        { local rc=0; bash "$fc" validate "$tmp/none.json" >/dev/null 2>&1 || rc=$?; t [ "$rc" -eq 2 ]; }
test_not_json()            { echo '{nope' > "$tmp/x.json"; local rc=0; bash "$fc" validate "$tmp/x.json" >/dev/null 2>&1 || rc=$?; t [ "$rc" -eq 2 ]; }
test_bad_version()         { t bad '.version = 2' 'version'; }
test_missing_caps_key()    { t bad 'del(.caps.express.runActions)' 'caps.express.runActions'; }
test_missing_section()     { t bad 'del(.caps.eval)' 'caps.eval'; }
test_string_int()          { t bad '.caps.normal.dailyBreacher = "6"' 'caps.normal.dailyBreacher'; }
test_float_int()           { t bad '.caps.normal.dailyBreacher = 1.5' 'caps.normal.dailyBreacher'; }
test_zero_cap()            { t bad '.caps.normal.runActions = 0' 'caps.normal.runActions'; }
test_over_ceiling_daily()  { t bad '.caps.sprint.dailyBreacher = 26' 'caps.sprint.dailyBreacher'; }
test_over_ceiling_actions(){ t bad '.caps.express.dailyActions = 61' 'caps.express.dailyActions'; }
test_over_ceiling_run()    { t bad '.caps.normal.runBreacher = 5' 'caps.normal.runBreacher'; }
test_over_ceiling_eval()   { t bad '.caps.eval.dailyCases = 41' 'caps.eval.dailyCases'; }
test_at_ceiling_ok()       { mut '.caps.sprint.dailyBreacher = 25'; t bash "$fc" validate "$tmp/m.json" >/dev/null; }
test_bad_date()            { t bad '.caps.sprint.until = "12/14/2026"' 'caps.sprint.until'; }
test_impossible_date()     { t bad '.caps.sprint.until = "2026-13-45"' 'caps.sprint.until'; }
test_bad_log_issue()       { t bad '.logIssues.dispatch = "93"' 'logIssues.dispatch'; }
test_bad_log_issue_old_id() { t bad '.logIssues.dispatch = "OPS-93"' 'logIssues.dispatch'; }   # Linear ids are gone (2026-12-11)
test_bad_log_issue_inj()   { t bad '.logIssues.eval = "OPS-1; rm"' 'logIssues.eval'; }
test_missing_stage()       { t bad 'del(.stages.review)' 'stages.review'; }
test_bad_model()           { t bad '.stages.plan.model = "gpt"' 'stages.plan.model'; }
test_model_array()         { t bad '.stages.plan.model = ["opus"]' 'stages.plan.model'; }
test_model_object()        { t bad '.stages.plan.model = {"a":"opus"}' 'stages.plan.model'; }
test_model_null()          { t bad '.stages.plan.model = null' 'stages.plan.model'; }
test_bad_agent()           { t bad '.stages.build.agent = ""' 'stages.build.agent'; }
test_agent_path()          { t bad '.stages.build.agent = "../x"' 'stages.build.agent'; }
test_time_zero()           { t bad '.stages.check.timeLimitMin = 0' 'stages.check.timeLimitMin'; }
test_time_over()           { t bad '.stages.check.timeLimitMin = 121' 'stages.check.timeLimitMin'; }
test_time_string()         { t bad '.stages.check.timeLimitMin = "5"' 'stages.check.timeLimitMin'; }
test_first_bad_path()      { mut '.version = 3 | .stages.plan.model = "x"'; local out; out="$(bash "$fc" validate "$tmp/m.json" 2>&1 || true)"; t m "$out" "*version*"; t nm "$out" "*stages.plan.model*"; }

test_get_scalar()          { t [ "$(bash "$fc" get caps.normal.dailyBreacher "$real")" = 6 ]; }
test_get_string()          { t [ "$(bash "$fc" get logIssues.dispatch "$real")" = GH-188 ]; }
test_get_nested()          { t [ "$(bash "$fc" get stages.plan.agent "$real")" = planner ]; }
test_get_missing()         { local rc=0; bash "$fc" get stages.nope.agent "$real" >/dev/null 2>&1 || rc=$?; t [ "$rc" -eq 2 ]; }
test_get_object_rejected() { local rc=0; bash "$fc" get caps "$real" >/dev/null 2>&1 || rc=$?; t [ "$rc" -eq 2 ]; }
test_get_bad_path()        { local rc=0; bash "$fc" get 'caps."x"|env' "$real" >/dev/null 2>&1 || rc=$?; t [ "$rc" -eq 2 ]; }
test_get_invalid_file()    { mut '.version = 2'; local rc=0; bash "$fc" get version "$tmp/m.json" >/dev/null 2>&1 || rc=$?; t [ "$rc" -eq 2 ]; }
test_usage()               { local rc=0; bash "$fc" bogus >/dev/null 2>&1 || rc=$?; t [ "$rc" -eq 2 ]; }

# Drift: every stage's agent file model: must equal the stage model.
agents() { mkdir -p "$tmp/agents"; rm -f "$tmp/agents"/*.md; cp "$here"/agents/*.md "$tmp/agents/"; }
test_drift_real_ok()       { t bash "$fc" drift "$real" "$here/agents" >/dev/null; }
test_drift_mismatch()      { agents; sed -i.bak 's/^model: .*/model: haiku/' "$tmp/agents/planner.md"; rm -f "$tmp/agents/"*.bak
  local rc=0 out; out="$(bash "$fc" drift "$real" "$tmp/agents" 2>&1)" || rc=$?; t [ "$rc" -eq 1 ]; t m "$out" "*planner*"; t m "$out" "*stages.plan.model*"; }
test_drift_missing_agent() { agents; rm "$tmp/agents/recon.md"; local rc=0; bash "$fc" drift "$real" "$tmp/agents" >/dev/null 2>&1 || rc=$?; t [ "$rc" -eq 1 ]; }
test_drift_no_model_line() { agents; sed -i.bak '/^model:/d' "$tmp/agents/sentinel.md"; rm -f "$tmp/agents/"*.bak; local rc=0; bash "$fc" drift "$real" "$tmp/agents" >/dev/null 2>&1 || rc=$?; t [ "$rc" -eq 1 ]; }

test_drift_array_model()   { mut '.stages.plan.model = ["opus"]'; local rc=0 out; out="$(bash "$fc" drift "$tmp/m.json" "$here/agents" 2>&1)" || rc=$?; t [ "$rc" -eq 2 ]; t nm "$out" "*no drift*"; }

# Never evaluated: command text inside values is not run.
test_never_evaluated()     { mut '.stages.plan.agent = "$(touch '"$tmp"'/pwned)"'; bash "$fc" validate "$tmp/m.json" >/dev/null 2>&1 || true
  bash "$fc" get stages.plan.agent "$tmp/m.json" >/dev/null 2>&1 || true; t [ ! -e "$tmp/pwned" ]; }

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "factory-config: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
