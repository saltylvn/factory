#!/usr/bin/env bash
# Separation of duties lint (OPS-172): every agents/<role>.md `tools:` stays inside the duty matrix
# in playbook/patterns/separation-of-duties.md (the one ```json block).
# Rules: no denied tool; nothing outside `allow`; save_document only planner; Write/Edit only breacher;
# sentinel-team no save_* tool; a PreToolUse hook calls `agent-guard.sh <role>`.
# The older "document write" lint lives here too (rule: save_document only planner).
# Usage: bash tests/duties.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
DOC="$here/playbook/patterns/separation-of-duties.md"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }

# matrix <doc> -> the json block
matrix() { awk '/^```json$/{f=1;next} /^```$/{f=0} f' "$1"; }
# granted <file> -> short tool names from `tools:`, one per line
granted() { sed -n 's/^tools: //p' "$1" | tr ',' '\n' | sed 's/^ *//; s/ *$//; s/.*__//'; }
# matches <name> <glob>...  (true when name matches any glob)
# shellcheck disable=SC2053  # the unquoted right side is the glob match
matches() { local n="$1" g; shift; for g in "$@"; do [[ "$n" == $g ]] && return 0; done; return 1; }

# violations <role> <agent-file> <doc> -> prints one line per violation; exit 1 if any
violations() {
  local role="$1" file="$2" doc="$3" m bad=0 tool
  m="$(matrix "$doc")"
  jq -e --arg r "$role" 'has($r)' <<<"$m" >/dev/null 2>&1 || { echo "$role: not in the duty matrix"; return 1; }
  local -a allow=() deny=()
  while IFS= read -r x; do allow+=("$x"); done < <(jq -r --arg r "$role" '.[$r].allow[]' <<<"$m")
  while IFS= read -r x; do deny+=("$x"); done < <(jq -r --arg r "$role" '.[$r].deny[]' <<<"$m")
  while IFS= read -r tool; do
    [[ -n "$tool" ]] || continue
    if matches "$tool" "${deny[@]}"; then echo "$role: holds denied tool $tool"; bad=1; fi
    if ! matches "$tool" "${allow[@]}"; then echo "$role: holds $tool, not in its allow list"; bad=1; fi
    if [[ "$tool" == save_document && "$role" != planner ]]; then echo "$role: only planner may hold save_document"; bad=1; fi
    if [[ ( "$tool" == Write || "$tool" == Edit ) && "$role" != breacher ]]; then echo "$role: only breacher may hold $tool"; bad=1; fi
    if [[ "$role" == sentinel-team && "$tool" == save_* ]]; then echo "$role: holds Linear write tool $tool"; bad=1; fi
  done < <(granted "$file")
  if ! grep -q '^  PreToolUse:' "$file" || ! grep -qE "agent-guard\.sh +$role([^A-Za-z-]|\$)" "$file"; then
    echo "$role: no PreToolUse hook calling agent-guard.sh $role"; bad=1
  fi
  return "$bad"
}

# fixture <dir> <role> <tools> <hook-role> -> writes <dir>/<role>.md
fixture() {
  { echo '---'; echo "name: $2"; echo "tools: $3"; echo 'hooks:'; echo '  PreToolUse:'
    echo '    - matcher: "Bash"'; echo '      hooks:'; echo '        - type: command'
    [[ -z "$4" ]] || echo "          command: \"bash \$HOME/Builder/scripts/agent-guard.sh $4\""
    echo '---'; } >"$1/$2.md"
}

test_matrix_block_is_valid() {
  local m; m="$(matrix "$DOC")"
  t jq -e 'type == "object"' <<<"$m" >/dev/null
  for r in breacher sentinel sentinel-team recon overwatch planner; do
    t jq -e --arg r "$r" '.[$r].allow | type == "array" and length > 0' <<<"$m" >/dev/null
    t jq -e --arg r "$r" '.[$r].deny | type == "array"' <<<"$m" >/dev/null
  done
}

test_every_agent_file_and_role_pair_up() {
  local f r roles
  roles="$(matrix "$DOC" | jq -r 'keys[]')"
  for f in "$here"/agents/*.md; do
    r="$(basename "$f" .md)"; [[ "$r" == README ]] && continue
    grep -qxF "$r" <<<"$roles" || { echo "  agent $r has no row in the matrix"; t false; continue; }
    t true
  done
  for r in $roles; do t [ -f "$here/agents/$r.md" ]; done
}

test_real_agents_pass() {
  local r out
  for r in $(matrix "$DOC" | jq -r 'keys[]'); do
    out="$(violations "$r" "$here/agents/$r.md" "$DOC" 2>&1)" || { echo "$out" | sed 's/^/  /'; t false; continue; }
    t true
  done
}

# negative fixtures: each must be rejected
test_denied_tool_fails() {
  local d; d="$(mktemp -d)"
  fixture "$d" sentinel "Bash, Read, mcp__x__get_issue, mcp__x__save_document" sentinel
  local out; out="$(violations sentinel "$d/sentinel.md" "$DOC" 2>&1)" && t false || t grep -q 'denied tool save_document' <<<"$out"
  t grep -q 'only planner may hold save_document' <<<"$out"
  rm -rf "$d"
}

test_write_edit_outside_breacher_fails() {
  local d out; d="$(mktemp -d)"
  fixture "$d" recon "Bash, Read, Write" recon
  out="$(violations recon "$d/recon.md" "$DOC" 2>&1)" && t false || t grep -q 'only breacher may hold Write' <<<"$out"
  rm -rf "$d"
}

test_sentinel_team_linear_write_fails() {
  local d out; d="$(mktemp -d)"
  fixture "$d" sentinel-team "Bash, Read, mcp__x__save_comment" sentinel-team
  out="$(violations sentinel-team "$d/sentinel-team.md" "$DOC" 2>&1)" && t false || t grep -q 'Linear write tool save_comment' <<<"$out"
  rm -rf "$d"
}

test_tool_outside_allow_list_fails() {
  local d out; d="$(mktemp -d)"
  fixture "$d" overwatch "Bash, Read, mcp__x__list_projects" overwatch
  out="$(violations overwatch "$d/overwatch.md" "$DOC" 2>&1)" && t false || t grep -q 'not in its allow list' <<<"$out"
  rm -rf "$d"
}

test_missing_hook_fails() {
  local d out; d="$(mktemp -d)"
  fixture "$d" sentinel "Bash, Read" ""
  out="$(violations sentinel "$d/sentinel.md" "$DOC" 2>&1)" && t false || t grep -q 'no PreToolUse hook' <<<"$out"
  fixture "$d" sentinel "Bash, Read" sentinel-team   # a sentinel-team hook is not a sentinel hook
  out="$(violations sentinel "$d/sentinel.md" "$DOC" 2>&1)" && t false || t grep -q 'no PreToolUse hook' <<<"$out"
  fixture "$d" sentinel "Bash, Read" sentinel        # control: the right hook passes
  t violations sentinel "$d/sentinel.md" "$DOC"
  rm -rf "$d"
}

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "duties: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
