#!/usr/bin/env bash
# Separation of duties lint (OPS-172): every agents/<role>.md `tools:` stays inside the duty matrix
# in playbook/patterns/separation-of-duties.md (the one ```json block).
# Rules: no denied tool; nothing outside `allow`; save_document only planner; Write/Edit only breacher;
# sentinel-team no save_* tool; a PreToolUse hook calls `agent-guard.sh <role>`.
# The agent half of the OPS-170 document-write lint lives here too (the skill half stays in agent-tools.test.sh).
# Usage: bash tests/duties.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
DOC="$here/playbook/patterns/separation-of-duties.md"
pass=0; fail=0
_not() { ! "$@"; }
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }

# matrix <doc> -> the json block
matrix() { awk '/^```json$/{f=1;next} /^```$/{f=0} f' "$1"; }
# frontmatter <file> -> the lines between the first two '---' (nothing when the file has no frontmatter)
frontmatter() { awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit } NR > 1' "$1"; }
# granted <file> -> short tool names from the frontmatter `tools:` line, one per line. Fails closed with a message
# (exit 1) when there is no tools: line (the agent would get every tool), it is empty, or it is a YAML list.
granted() {
  local fm line val
  fm="$(frontmatter "$1")"
  line="$(grep -E '^tools:' <<<"$fm" || true)"
  [[ -n "$line" ]] || { echo "no tools: line (gets every tool)"; return 1; }
  val="${line#tools:}"; val="${val# }"
  if [[ -z "${val// /}" ]]; then
    if grep -A1 -E '^tools:' <<<"$fm" | grep -qE '^ *- '; then echo "tools: is a YAML list; use the comma form (tools: A, B)"; else echo "tools: is empty"; fi
    return 1
  fi
  tr ',' '\n' <<<"$val" | sed 's/^ *//; s/ *$//; s/.*__//'
}
# Document-write lint, agent half (OPS-170, folded in by OPS-172): only DOC_WRITERS may hold a Linear document-write
# tool, and an allowlist cannot scope it to one doc (the "Factory settings" doc). The skill half stays in agent-tools.test.sh.
DOC_WRITERS="planner"
DOC_WRITE='(save|create|update|delete)_document|document(Create|Update|Delete)'
SAVE_DOC='mcp__8f1ebf74-6986-4ce7-9cf3-55e8686081db__save_document'
# agent_doc_violations <root>: one line per agent that grants a document-write tool it may not have.
agent_doc_violations() {
  local r="$1" f name tools
  for f in "$r"/agents/*.md; do
    name="$(basename "$f" .md)"; [ "$name" = README ] && continue
    tools="$(frontmatter "$f" | grep -E '^tools:' || true)"
    # Every agent, Planner too, needs an explicit allowlist: no tools: line means every session tool.
    [ -n "$tools" ] || { echo "agent $name has no tools: line (gets every tool)"; continue; }
    # A bare server name (or server wildcard) grants all of its tools, save_document included.
    tr ',' '\n' <<<"${tools#tools:}" | sed 's/^ *//; s/ *$//' | awk '/^mcp__/ { s = substr($0, 6); if (index(s, "__") == 0 || s ~ /__\*$/) f = 1 } END { exit !f }' \
      && { echo "agent $name grants a whole MCP server"; continue; }
    grep -qxF "$name" < <(tr ' ' '\n' <<<"$DOC_WRITERS") && continue
    grep -qE "$DOC_WRITE" <<<"$tools" && echo "agent $name grants a document-write tool"
  done
  true
}
# OPS-240 / SLTY-180: an agent's Linear tools come only from its OWN inline server `linear-<role>` (an app user whose id the
# registry issued), never from the shared connector (the Commander's own login) or another role's server. A Linear-named tool
# (short name in LINEAR_TOOLS) from any other server fails. sentinel-team reads through Sentinel's server (read tools only).
LINEAR_MCP='8f1ebf74-6986-4ce7-9cf3-55e8686081db'   # the shared connector: denied for every agent
own_linear_server() { case "$1" in sentinel-team) echo linear-sentinel ;; *) echo "linear-$1" ;; esac; }
LINEAR_TOOLS='get_issue save_issue save_comment list_comments get_document save_document list_issues list_projects list_issue_labels list_documents'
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
  # An empty list would trip `set -u` on bash 3.2 and means the matrix is unfinished: say so.
  [[ ${#allow[@]} -gt 0 ]] || { echo "$role: empty allow list in the matrix"; return 1; }
  [[ ${#deny[@]} -gt 0 ]] || { echo "$role: empty deny list in the matrix"; return 1; }
  local tools raw t1 server short
  tools="$(granted "$file")" || { echo "$role: $tools"; return 1; }
  # OPS-240: check the full names too. granted() strips the server id, so a Linear tool from another server would pass by its short name.
  raw="$(frontmatter "$file" | grep -E '^tools:' | sed 's/^tools: *//' | tr ',' '\n' | sed 's/^ *//; s/ *$//')"
  while IFS= read -r t1; do
    [[ "$t1" == mcp__* ]] || continue
    server="${t1#mcp__}"; server="${server%%__*}"; short="${t1#mcp__*__}"
    if matches "$short" $LINEAR_TOOLS && [[ "$server" != "$(own_linear_server "$role")" ]]; then
      echo "$role: holds $short from foreign server $server, not its own $(own_linear_server "$role")"; bad=1
    fi
  done <<<"$raw"
  while IFS= read -r tool; do
    [[ -n "$tool" ]] || continue
    if matches "$tool" "${deny[@]}"; then echo "$role: holds denied tool $tool"; bad=1; fi
    if ! matches "$tool" "${allow[@]}"; then echo "$role: holds $tool, not in its allow list"; bad=1; fi
    if [[ "$tool" == save_document && "$role" != planner ]]; then echo "$role: only planner may hold save_document"; bad=1; fi
    if [[ ( "$tool" == Write || "$tool" == Edit ) && "$role" != breacher ]]; then echo "$role: only breacher may hold $tool"; bad=1; fi
    if [[ "$role" == sentinel-team && "$tool" == save_* ]]; then echo "$role: holds Linear write tool $tool"; bad=1; fi
  done <<<"$tools"
  # Look only inside the PreToolUse entry: from `  PreToolUse:` to the next key at the same or lower indent.
  local pre; pre="$(frontmatter "$file" | awk '/^  PreToolUse:/ { f = 1; next } f && /^ ? ?[^ ]/ { f = 0 } f')"
  if ! grep -qE "agent-guard\.sh +$role([^A-Za-z-]|\$)" <<<"$pre"; then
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


# --- OPS-172 round 1: fail-open and fold-in fixtures ---
test_no_tools_line_fails() {
  local d out; d="$(mktemp -d)"
  printf -- '---\nname: sentinel\ndescription: no tools line\nhooks:\n  PreToolUse:\n    - hooks:\n        - command: "bash $HOME/Builder/scripts/agent-guard.sh sentinel"\n---\ntools: Read\n' >"$d/sentinel.md"
  out="$(violations sentinel "$d/sentinel.md" "$DOC" 2>&1)" && t false || t grep -q 'no tools: line' <<<"$out"
  rm -rf "$d"
}

test_yaml_list_tools_fails() {
  local d out; d="$(mktemp -d)"
  printf -- '---\nname: sentinel\ntools:\n  - Bash\n  - mcp__x__save_document\nhooks:\n  PreToolUse:\n    - hooks:\n        - command: "bash $HOME/Builder/scripts/agent-guard.sh sentinel"\n---\n' >"$d/sentinel.md"
  out="$(violations sentinel "$d/sentinel.md" "$DOC" 2>&1)" && t false || t grep -q 'YAML list' <<<"$out"
  rm -rf "$d"
}

test_empty_tools_value_fails() {
  local d out; d="$(mktemp -d)"
  fixture "$d" sentinel "" sentinel
  out="$(violations sentinel "$d/sentinel.md" "$DOC" 2>&1)" && t false || t grep -q 'tools: is empty' <<<"$out"
  rm -rf "$d"
}

test_hook_must_be_in_pretooluse_entry() {
  local d out; d="$(mktemp -d)"
  # agent-guard.sh sentinel is named in the description and a PostToolUse hook, but PreToolUse calls something else.
  printf -- '---\nname: sentinel\ndescription: run agent-guard.sh sentinel\ntools: Bash, Read\nhooks:\n  PreToolUse:\n    - hooks:\n        - command: "bash other.sh"\n  PostToolUse:\n    - hooks:\n        - command: "bash $HOME/Builder/scripts/agent-guard.sh sentinel"\n---\n' >"$d/sentinel.md"
  out="$(violations sentinel "$d/sentinel.md" "$DOC" 2>&1)" && t false || t grep -q 'no PreToolUse hook' <<<"$out"
  rm -rf "$d"
}

test_edit_and_notebookedit_outside_breacher_fail() {
  local d out tool; d="$(mktemp -d)"
  for tool in Edit NotebookEdit; do
    fixture "$d" recon "Bash, Read, $tool" recon
    out="$(violations recon "$d/recon.md" "$DOC" 2>&1)" && t false || t grep -qE "holds denied tool $tool" <<<"$out"
  done
  fixture "$d" recon "Bash, Read, Edit" recon
  out="$(violations recon "$d/recon.md" "$DOC" 2>&1)" || true
  t grep -q 'only breacher may hold Edit' <<<"$out"
  rm -rf "$d"
}

test_empty_deny_list_gives_clear_message() {
  local d out; d="$(mktemp -d)"
  sed 's/"deny": \["Write", "Edit", "NotebookEdit", "save_document", "firecrawl_\*"\]/"deny": []/' "$DOC" >"$d/doc.md"
  fixture "$d" sentinel "Bash, Read" sentinel
  out="$(violations sentinel "$d/sentinel.md" "$d/doc.md" 2>&1)" && t false || t grep -q 'empty deny list' <<<"$out"
  rm -rf "$d"
}

# Moved from tests/agent-tools.test.sh (OPS-170): the AGENT half of the document-write lint.
# One owner per rule: the skill half (SKILL.md allowed/disallowed-tools) stays in agent-tools.test.sh.
test_only_planner_holds_document_tools() {
  local v; v="$(agent_doc_violations "$here")"
  [ -z "$v" ] && t true || { echo "$v" | sed 's/^/  /'; t false; }
}

test_agent_doc_write_lint_fires() {
  local r; r="$(mktemp -d)"; mkdir -p "$r/agents"
  printf -- '---\nname: recon\ntools: Read, %s\n---\n' "$SAVE_DOC" > "$r/agents/recon.md"
  printf -- '---\nname: planner\ntools: Read, %s\n---\n' "$SAVE_DOC" > "$r/agents/planner.md"
  # No tools: line = every session tool, save_document included (Sentinel round 1); a whole MCP server grants it too.
  printf -- '---\nname: bare\ndescription: no tools line\n---\ntools: Read\n' > "$r/agents/bare.md"
  printf -- '---\nname: wide\ntools: Read, mcp__8f1ebf74-6986-4ce7-9cf3-55e8686081db\n---\n' > "$r/agents/wide.md"
  printf -- '---\nname: star\ntools: Read, mcp__linear__*\n---\n' > "$r/agents/star.md"
  printf '# README, no frontmatter\n' > "$r/agents/README.md"
  t [ "$(agent_doc_violations "$r" | sort | tr '\n' '|')" = "agent bare has no tools: line (gets every tool)|agent recon grants a document-write tool|agent star grants a whole MCP server|agent wide grants a whole MCP server|" ]
  rm -rf "$r"
}

# --- OPS-240: pin the Linear connector id; ticket references in the Enforced-by column ---
test_foreign_server_linear_tool_fails() {
  local d out; d="$(mktemp -d)"
  # Another MCP server exposing a Linear-named tool must not pass the allow list by its short name.
  fixture "$d" sentinel "Bash, Read, mcp__deadbeef-0000-4000-8000-000000000000__save_issue" sentinel
  out="$(violations sentinel "$d/sentinel.md" "$DOC" 2>&1)" && t false || t grep -q 'foreign server' <<<"$out"
  # The shared connector (the Commander's login) and another role's server both fail; the role's own server passes.
  fixture "$d" sentinel "Bash, Read, mcp__${LINEAR_MCP}__save_issue" sentinel
  out="$(violations sentinel "$d/sentinel.md" "$DOC" 2>&1)" && t false || t grep -q 'foreign server' <<<"$out"
  fixture "$d" recon "Bash, Read, mcp__linear-sentinel__get_issue" recon
  out="$(violations recon "$d/recon.md" "$DOC" 2>&1)" && t false || t grep -q 'not its own linear-recon' <<<"$out"
  fixture "$d" sentinel "Bash, Read, mcp__linear-sentinel__save_issue" sentinel
  t violations sentinel "$d/sentinel.md" "$DOC"
  rm -rf "$d"
}

# SLTY-180: each agent file defines its own inline Linear server (HTTP, headersHelper = linear-token.sh <role>), names only that
# server's tools, and denies the shared connector. Frontmatter only; the identity itself is checked live (agents/README.md).
test_agents_define_their_own_linear_server() {
  local f a tr fm
  for f in "$here"/agents/*.md; do
    a="$(basename "$f" .md)"; [ "$a" = README ] && continue
    tr="$(own_linear_server "$a")"; tr="${tr#linear-}"; fm="$(frontmatter "$f")"
    t grep -q "^  - linear-$tr:\$" <<<"$fm"
    t grep -q '^      type: http$' <<<"$fm"
    t grep -q '^      url: https://mcp.linear.app/mcp$' <<<"$fm"
    t grep -qF "headersHelper: \"bash \$HOME/Builder/scripts/linear-token.sh $tr\"" <<<"$fm"
    t grep -qE "^disallowedTools:.*mcp__$LINEAR_MCP" <<<"$fm"
    t _not grep -qF "mcp__${LINEAR_MCP}__" "$f"            # no allowlist entry from the shared connector
    t [ "$(grep -c '^  - linear-' <<<"$fm")" -eq 1 ]       # exactly one Linear server per agent
  done
}

test_enforced_by_ticket_refs_are_valid() {
  # Every "planned (...)" in the Enforced-by column (table field 5) names OPS-<n>, or says no ticket yet / ticket to follow.
  local bad=0 ref
  while IFS= read -r ref; do
    [[ -n "$ref" ]] || continue
    if [[ "$ref" =~ ^OPS-[0-9]+ || "$ref" == *"no ticket yet"* || "$ref" == *"ticket to follow"* ]]; then :; else
      echo "  bad ticket reference in Enforced-by: planned ($ref)"; bad=1
    fi
  done < <(awk -F'|' '/^\|/ { print $5 }' "$DOC" | grep -oE 'planned \([^)]*\)' | sed -E 's/^planned \((.*)\)$/\1/')
  t [ "$bad" -eq 0 ]
}

test_approve_row_names_decisions_not_ops174() {
  local row
  row="$(awk -F'|' '/^\| Approve to build/ { print $5 }' "$DOC")"
  t [ -n "$row" ]
  t grep -q 'Decisions 2' <<<"$row"
  t bash -c "! grep -q 'OPS-174' <<<\"\$1\"" _ "$row"
}

test_kill_switch_row_points_at_ops237() {
  local row
  row="$(awk -F'|' '/^\| Kill switch/ { print $5 }' "$DOC")"
  t grep -q 'OPS-237' <<<"$row"
  t bash -c "! grep -q 'ticket to follow' <<<\"\$1\"" _ "$row"
}

test_review_row_marks_sentinel_guard_live() {
  # OPS-240 round 1: #63 merged the Sentinel-only review guard, so the Review row must call it live and cite #63.
  local row
  row="$(awk -F'|' '/^\| Review: the verdict/ { print $5 }' "$DOC")"
  t [ -n "$row" ]
  t grep -q '\*\*live\*\* Guard: only Sentinel posts reviews' <<<"$row"
  t grep -q '#63' <<<"$row"
  t bash -c "! grep -q 'in progress' <<<\"\$1\"" _ "$row"
}

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "duties: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
