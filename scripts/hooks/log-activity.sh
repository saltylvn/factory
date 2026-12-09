#!/usr/bin/env bash
# Activity log hook (PostToolUse, SubagentStart, SubagentStop, Stop). Observe-only: always exits 0.
# Appends {ts,event,session,role?,tool,path?,ms?,ok} to logs/activity/YYYY-MM-DD.jsonl.
# Only the fields below are copied. Command text, prompts and tool output are never read into the line.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
. "$here/lib.sh"

hook_read_input observe
hook_root_ok || exit 0
role="${FACTORY_ROLE:-}"
[[ -z "$role" || "$role" =~ ^[a-z-]{1,32}$ ]] || role="unknown"
# Strings are reduced to a safe charset; the path is its basename only (never shell-active text).
line="$(printf '%s' "$HOOK_INPUT" | jq -c --arg ts "$(date -u +%FT%TZ)" --arg role "$role" '
  def safe: gsub("[^A-Za-z0-9._:-]"; "_") | .[0:80];
  {
    ts: $ts,
    event: ((.hook_event_name | strings | safe) // "unknown"),
    session: ((.session_id | strings | safe) // ""),
    role: (if $role == "" then null else $role end),
    tool: ((.tool_name | strings | safe) // ""),
    path: (if (.tool_input | type) == "object" and ((.tool_input.file_path // null) | type) == "string"
           then (.tool_input.file_path | split("/") | last | safe) else null end),
    ms: (if (.duration_ms | type) == "number" then .duration_ms else null end),
    ok: (if (.tool_response | type) == "object"
            and (.tool_response.is_error == true or .tool_response.success == false)
         then false else true end)
  } | with_entries(select(.value != null))' 2>/dev/null)" || exit 0
[[ -n "$line" ]] && hook_log_line "$line"
exit 0
