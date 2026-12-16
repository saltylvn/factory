#!/usr/bin/env bash
# Cold-start and token metrics per agent type from Claude Code subagent transcripts (GH-180 part a, component 7).
# Usage: agent-metrics.sh [--since YYYY-MM-DD] [dir...]
#   dir: folders holding agent-*.jsonl transcripts and their agent-*.meta.json (default: every
#        ~/.claude/projects/*/*/subagents). Prints one TSV row per agent type, sorted by name:
#   agent runs edited calls_to_edit_med calls_to_edit_p75 secs_to_edit_med secs_to_edit_p75 calls_med calls_p75 first_tokens_med cache_read_pct
# - calls_to_edit / secs_to_edit: tool calls and seconds before the first Edit, Write, MultiEdit or NotebookEdit, over the
#   runs that edited ("edited" counts them). Read-only roles (Sentinel, Recon, Overwatch) show "-" there: read calls_* instead.
# - first_tokens: prompt tokens of the first model request (input + cache read + cache write), the fixed cost of a start.
# - cache_read_pct: cache-read share of all prompt tokens over every request; higher means the shared prefix is reused.
# - Medians and p75 are nearest-rank, so every value is one a real run had. The type comes from the meta file
#   (agentType, agent_type or subagent_type), else "unknown".
# Read-only and local: it reads transcripts and prints counts and durations only, never prompt or ticket text.
# Exit 2 on bad usage or a transcript that is not JSON lines (fails closed). Design: playbook/design/shared-context.md.
set -euo pipefail
die() { echo "agent-metrics.sh: $*" >&2; exit 2; }
since=""; dirs=()
while (( $# )); do
  case "$1" in
    --since) [[ "${2:-}" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || die "--since needs YYYY-MM-DD"; since="$2"; shift 2 ;;
    -*) die "usage: agent-metrics.sh [--since YYYY-MM-DD] [dir...]" ;;
    *) [[ -d "$1" ]] || die "not a folder: $1"; dirs+=("$1"); shift ;;
  esac
done
if (( ${#dirs[@]} == 0 )); then
  shopt -s nullglob
  dirs=("$HOME"/.claude/projects/*/*/subagents)
  shopt -u nullglob
fi

# One JSON object per run: {type, start, calls, to_edit, secs, first, read, prompt}.
runs() {
  local d f meta type
  for d in "${dirs[@]}"; do
    for f in "$d"/agent-*.jsonl; do
      [[ -f "$f" ]] || continue
      meta="${f%.jsonl}.meta.json"; type="unknown"
      if [[ -f "$meta" ]]; then
        type="$(jq -r '(.agentType // .agent_type // .subagent_type // "unknown") | tostring' "$meta" 2>/dev/null)" || die "bad meta file: $meta"
      fi
      jq -s -c --arg type "$type" '
        def ts: (.timestamp // empty) | tostring | sub("\\.[0-9]+"; "") | try (
            if test("Z$") then fromdateiso8601
            else capture("^(?<b>.{19})(?<sg>[+-])(?<h>[0-9]{2}):?(?<m>[0-9]{2})$")
              | ((.b + "Z") | fromdateiso8601) - (if .sg == "+" then 1 else -1 end) * ((.h | tonumber) * 3600 + (.m | tonumber) * 60)
            end) catch empty;
        def prompt: (.input_tokens // 0) + (.cache_read_input_tokens // 0) + (.cache_creation_input_tokens // 0);
        [ .[] | select(type == "object") ] as $l
        | ([ $l[] | ts ] | first) as $t0
        | [ $l[] | select(.type == "assistant") | . as $m | ($m | ts) as $t
            | ($m.message.content // []) | if type == "array" then .[] else empty end
            | select(type == "object" and .type == "tool_use") | {name, t: $t} ] as $uses
        | ([ $uses | to_entries[] | select(.value.name | IN("Edit", "Write", "MultiEdit", "NotebookEdit")) ] | first) as $e
        | [ $l[] | select(.type == "assistant") | .message.usage // empty ] as $u
        | { type: $type, start: (if $t0 then ($t0 | strftime("%Y-%m-%d")) else null end), calls: ($uses | length),
            to_edit: (if $e then $e.key else null end),
            secs: (if $e and $e.value.t and $t0 then ($e.value.t - $t0 | floor) else null end),
            first: (if ($u | length) > 0 then ($u[0] | prompt) else null end),
            read: ([ $u[] | .cache_read_input_tokens // 0 ] | add // 0), prompt: ([ $u[] | prompt ] | add // 0) }' "$f" \
        || die "not JSON lines: $f"
    done
  done
}

echo -e "agent\truns\tedited\tcalls_to_edit_med\tcalls_to_edit_p75\tsecs_to_edit_med\tsecs_to_edit_p75\tcalls_med\tcalls_p75\tfirst_tokens_med\tcache_read_pct"
runs | jq -s -r --arg since "$since" '
  def rank(p): map(select(. != null)) | sort | if length == 0 then "-" else .[((length * p) | ceil) - 1 | if . < 0 then 0 else . end] end;
  map(select($since == "" or (.start != null and .start >= $since)))
  | group_by(.type)[]
  | [ .[0].type, length, (map(select(.to_edit != null)) | length),
      (map(.to_edit) | rank(0.5)), (map(.to_edit) | rank(0.75)), (map(.secs) | rank(0.5)), (map(.secs) | rank(0.75)),
      (map(.calls) | rank(0.5)), (map(.calls) | rank(0.75)), (map(.first) | rank(0.5)),
      ((map(.read) | add) as $r | (map(.prompt) | add) as $p | if $p > 0 then ($r * 100 / $p | floor) else "-" end) ]
  | map(tostring) | join("\t")'
