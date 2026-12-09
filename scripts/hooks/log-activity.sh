#!/usr/bin/env bash
# Activity log hook (PostToolUse, SubagentStart, SubagentStop, Stop). Observe-only: always exits 0.
# Appends {ts,event,session,role?,tool,path?,ms?,ok} to logs/activity/YYYY-MM-DD.jsonl.
# Only the fields below are copied. Command text, prompts and tool output are never read into the line.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
. "$here/lib.sh"

hook_read_input observe
line="$(printf '%s' "$HOOK_INPUT" | jq -c --arg ts "$(date -u +%FT%TZ)" --arg role "${FACTORY_ROLE:-}" '
  {
    ts: $ts,
    event: (.hook_event_name // "unknown"),
    session: (.session_id // ""),
    role: (if $role == "" then null else $role end),
    tool: (.tool_name // ""),
    path: (if (.tool_input | type) == "object" and ((.tool_input.file_path // null) | type) == "string"
           then .tool_input.file_path else null end),
    ms: (if (.duration_ms | type) == "number" then .duration_ms else null end),
    ok: (if (.tool_response | type) == "object"
            and ((.tool_response.is_error // false) == true or (.tool_response.success // true) == false)
         then false else true end)
  } | with_entries(select(.value != null))' 2>/dev/null)" || exit 0
[[ -n "$line" ]] && hook_log_line "$line"
exit 0
