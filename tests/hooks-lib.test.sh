#!/usr/bin/env bash
# Tests for scripts/hooks/lib.sh, log-activity.sh and notify.sh. Usage: bash tests/hooks-lib.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
h="$here/scripts/hooks"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
tmp="$(cd -P "$tmp" && pwd -P)"
# A stand-in Factory repo: a git worktree root containing ops/.
git init -q "$tmp" && mkdir -p "$tmp/ops"
export FACTORY_ROOT="$tmp"
unset HOOK_MODE || true
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
code_of() { set +e; "$@" >/dev/null 2>&1; local c=$?; set -e; echo "$c"; }
logfile() { echo "$tmp/logs/activity/$(date -u +%F).jsonl"; }
reset() { rm -rf "$tmp/logs"; }
# A throwaway hook: read input in the given mode, then block with a fixed reason.
lib_hook() {
  printf '%s' "$2" | HOOK_MODE="${3:-}" bash -c '. "$1/lib.sh"; hook_read_input "$2"; hook_block "demo-reason"' _ "$h" "$1"
}
# read_only <mode> <stdin> [HOOK_MODE]: only reads input (no explicit block)
read_only() {
  printf '%s' "$2" | HOOK_MODE="${3:-}" bash -c '. "$1/lib.sh"; hook_read_input "$2"' _ "$h" "$1"
}

test_reads_valid_json() {
  out="$(printf '{"tool_name":"Read"}' | bash -c '. "$1/lib.sh"; hook_read_input observe; hook_field .tool_name' _ "$h")"
  t [ "$out" = "Read" ]
}
test_observe_fails_open_on_garbage() { t [ "$(code_of read_only observe 'not json')" -eq 0 ]; }
test_observe_fails_open_on_empty() { t [ "$(code_of read_only observe '')" -eq 0 ]; }
test_enforce_fails_closed_on_garbage() { t [ "$(code_of read_only enforce 'not json')" -eq 2 ]; }
test_enforce_fails_closed_on_empty() { t [ "$(code_of read_only enforce '')" -eq 2 ]; }
test_enforce_valid_input_passes_read() { t [ "$(code_of read_only enforce '{"a":1}')" -eq 0 ]; }
test_block_exits_2_by_default() { t [ "$(code_of lib_hook enforce '{}')" -eq 2 ]; }
test_dry_run_block_exits_0_and_logs() {
  reset
  t [ "$(code_of lib_hook enforce '{}' dry-run)" -eq 0 ]
  t grep -q '"event":"WOULD_BLOCK"' "$(logfile)"
  t grep -q '"reason":"demo-reason"' "$(logfile)"
}
test_dry_run_turns_unreadable_enforce_into_would_block() {
  reset
  t [ "$(code_of read_only enforce 'garbage' dry-run)" -eq 0 ]
  t grep -q 'WOULD_BLOCK' "$(logfile)"
}
test_real_block_does_not_log_would_block() {
  reset; lib_hook enforce '{}' >/dev/null 2>&1 || true
  t [ ! -e "$(logfile)" ]
}

hook_json() { printf '{"hook_event_name":"%s","session_id":"s1","tool_name":"%s","tool_input":%s,"tool_response":%s}' "$1" "$2" "$3" "$4"; }
test_log_activity_line_shape() {
  reset
  hook_json PostToolUse Edit '{"file_path":"/x/a.ts"}' '{"success":true}' | FACTORY_ROLE=breacher bash "$h/log-activity.sh"
  line="$(cat "$(logfile)")"
  t [ "$(printf '%s\n' "$line" | wc -l | tr -d ' ')" -eq 1 ]
  t [ "$(jq -r '[.event,.session,.role,.tool,.path,.ok]|join("|")' <<<"$line")" = "PostToolUse|s1|breacher|Edit|a.ts|true" ]
  t [ "$(jq -r '.ts|test("^[0-9]{4}-")' <<<"$line")" = "true" ]
}
test_log_activity_ok_false_on_error() {
  reset
  hook_json PostToolUse Bash '{"command":"ls"}' '{"is_error":true}' | bash "$h/log-activity.sh"
  t [ "$(jq -r .ok "$(logfile)")" = "false" ]
}
test_log_activity_ms_when_present() {
  reset
  hook_json PostToolUse Read '{"file_path":"/a"}' '{}' | jq -c '.duration_ms=42' | bash "$h/log-activity.sh"
  t [ "$(jq -r .ms "$(logfile)")" = "42" ]
}
test_log_activity_lifecycle_events() {
  reset
  printf '{"hook_event_name":"SubagentStop","session_id":"s2"}' | bash "$h/log-activity.sh"
  printf '{"hook_event_name":"Stop","session_id":"s2"}' | bash "$h/log-activity.sh"
  t [ "$(wc -l <"$(logfile)" | tr -d ' ')" -eq 2 ]
  t [ "$(jq -r .event "$(logfile)" | tr '\n' ,)" = "SubagentStop,Stop," ]
}
test_log_activity_scrubs_secrets_and_prompts() {
  reset
  tok="FAKE_TOKEN_abcdef1234567890"
  prompt="please delete everything for client Acme"
  jq -cn --arg tok "$tok" --arg p "$prompt" '{hook_event_name:"PostToolUse",session_id:"s3",tool_name:"Bash",
    tool_input:{command:("curl -H " + $tok)},tool_response:{stdout:$tok,output:$p},prompt:$p,description:$p}' | bash "$h/log-activity.sh"
  t grep -q '"tool":"Bash"' "$(logfile)"
  t [ "$(grep -c -e "$tok" -e "Acme" -e curl "$(logfile)" || true)" -eq 0 ]
}
test_log_activity_prompt_text_never_logged() {
  reset
  jq -cn '{hook_event_name:"Stop",session_id:"s4",prompt:"secret prompt text"}' | bash "$h/log-activity.sh"
  t [ "$(grep -c "secret prompt" "$(logfile)" || true)" -eq 0 ]
}
test_log_activity_fails_open() {
  reset
  t [ "$(code_of bash -c 'printf "garbage" | bash "$1/log-activity.sh"' _ "$h")" -eq 0 ]
  t [ ! -e "$(logfile)" ]
}

test_log_activity_ok_false_on_success_false() {
  reset
  hook_json PostToolUse Edit '{"file_path":"/a"}' '{"success":false}' | bash "$h/log-activity.sh"
  t [ "$(jq -r .ok "$(logfile)")" = "false" ]
}
test_log_activity_non_string_fields_are_not_copied() {
  reset
  printf '{"hook_event_name":{"x":1},"session_id":["a"],"tool_name":{"y":2}}' | bash "$h/log-activity.sh"
  t [ "$(jq -r '[.event,.session,.tool]|join("|")' "$(logfile)")" = "unknown||" ]
}
test_log_activity_role_validated() {
  reset
  hook_json PostToolUse Read '{"file_path":"/a"}' '{}' | FACTORY_ROLE='Bad;Role' bash "$h/log-activity.sh"
  t [ "$(jq -r .role "$(logfile)")" = "unknown" ]
}
test_log_activity_shell_text_in_path_is_neutralised() {
  reset
  hook_json PostToolUse Edit '{"file_path":"/tmp/$(touch /tmp/pwn-x)`id`/a$b"}' '{}' | bash "$h/log-activity.sh"
  t [ "$(grep -c -e '\$' -e '`' "$(logfile)" || true)" -eq 0 ]
}
test_symlinked_logs_dir_refused() {
  reset; mkdir -p "$tmp/elsewhere"; ln -s "$tmp/elsewhere" "$tmp/logs"
  printf '{"hook_event_name":"Stop"}' | bash "$h/log-activity.sh" 2>/dev/null
  t [ -z "$(find "$tmp/elsewhere" -type f)" ]
  rm -rf "$tmp/logs" "$tmp/elsewhere"
}
test_symlinked_activity_dir_refused() {
  reset; mkdir -p "$tmp/logs" "$tmp/elsewhere"; ln -s "$tmp/elsewhere" "$tmp/logs/activity"
  printf '{"hook_event_name":"Stop"}' | bash "$h/log-activity.sh" 2>/dev/null
  t [ -z "$(find "$tmp/elsewhere" -type f)" ]
  rm -rf "$tmp/logs" "$tmp/elsewhere"
}
test_symlinked_day_file_refused() {
  reset; mkdir -p "$tmp/logs/activity"; : >"$tmp/target.txt"; ln -s "$tmp/target.txt" "$(logfile)"
  hook_json PostToolUse Edit '{"file_path":"/tmp/$(id)"}' '{}' | bash "$h/log-activity.sh" 2>"$tmp/err.txt"
  t [ ! -s "$tmp/target.txt" ]
  t [ -s "$tmp/err.txt" ]
  rm -f "$tmp/target.txt" "$tmp/err.txt"
}
test_dry_run_would_block_refuses_symlinked_file() {
  reset; mkdir -p "$tmp/logs/activity"; : >"$tmp/target.txt"; ln -s "$tmp/target.txt" "$(logfile)"
  t [ "$(code_of lib_hook enforce '{}' dry-run)" -eq 0 ]
  t [ ! -s "$tmp/target.txt" ]
  rm -f "$tmp/target.txt"
}
test_log_files_are_private() {
  reset
  printf '{"hook_event_name":"Stop"}' | bash "$h/log-activity.sh"
  # GNU stat first: on Linux `stat -f` means filesystem status and exits 0 with other output.
  t [ "$(stat -c %a "$(logfile)" 2>/dev/null || stat -f %Lp "$(logfile)")" = "600" ]
}
test_bad_factory_root_writes_nothing() {
  reset; bad="$(mktemp -d)"
  printf '{"hook_event_name":"Stop"}' | FACTORY_ROOT="$bad" bash "$h/log-activity.sh"
  t [ ! -e "$bad/logs" ]
  rm -rf "$bad"
}

fake_osascript() {
  rm -rf "${tmp:?}/bin" "${tmp:?}/osa.out"; mkdir -p "$tmp/bin"
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/osa.out"\n' "$tmp" >"$tmp/bin/osascript"; chmod +x "$tmp/bin/osascript"
}
test_notify_event_type_only() {
  fake_osascript
  jq -cn '{hook_event_name:"Notification",notification_type:"permission_prompt",message:"Approve OPS-199 Acme ticket text"}' | PATH="$tmp/bin:$PATH" bash "$h/notify.sh"
  t [ -s "$tmp/osa.out" ]
  t grep -q "permission_prompt" "$tmp/osa.out"
  t [ "$(grep -c -e Acme -e OPS-199 "$tmp/osa.out" || true)" -eq 0 ]
}
test_notify_noop_without_osascript() {
  rm -rf "${tmp:?}/bin" "${tmp:?}/osa.out"; mkdir -p "$tmp/bin"
  for c in jq cat bash dirname git; do ln -sf "$(command -v "$c")" "$tmp/bin/$c"; done
  # Without the `command -v osascript` guard the trace would show an osascript call.
  trace="$(printf '{"hook_event_name":"Notification"}' | PATH="$tmp/bin" /bin/bash -x "$h/notify.sh" 2>&1 >/dev/null || true)"
  t [ "$(printf '%s\n' "$trace" | grep -c '^+* osascript -e' || true)" -eq 0 ]
  t [ "$(code_of bash -c 'printf "{\"hook_event_name\":\"Notification\"}" | PATH="$1" /bin/bash "$2/notify.sh"' _ "$tmp/bin" "$h")" -eq 0 ]
  t [ ! -e "$tmp/osa.out" ]
}
test_notify_fails_open_on_garbage() { t [ "$(code_of bash -c 'printf "zz" | bash "$1/notify.sh"' _ "$h")" -eq 0 ]; }

while IFS= read -r f; do "$f"; done < <(declare -F | awk '{print $3}' | grep '^test_')
echo "hooks-lib: $pass passed, $fail failed"
[[ $fail -eq 0 ]]
