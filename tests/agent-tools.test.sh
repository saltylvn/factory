#!/usr/bin/env bash
# Each headless agent's tool allowlist (agents/<agent>.md `tools:`) covers what its skills use,
# and grants no write tool its skills don't need. A skill "uses" a tool when its SKILL.md names
# it, or by these rules: Context7 -> resolve-library-id + query-docs; "start every comment with
# `[" -> save_comment; "design doc link" -> get_document; Firecrawl -> firecrawl_search/scrape.
# Usage: bash tests/agent-tools.test.sh   (/dispatch runs inline as Overwatch, so it has no row.)
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }

# skill -> agent that runs it headless
SKILL_AGENT="status-report:overwatch plan:planner breach:breacher sentinel:sentinel recon:recon"
MCP='list_issues|get_issue|save_issue|save_comment|list_comments|list_projects|list_issue_statuses|list_issue_labels|save_document|get_document|list_documents|resolve-library-id|query-docs|firecrawl_search|firecrawl_scrape|PushNotification'

# uses <skill.md> -> tool short names the skill needs, one per line
uses() {
  local f="$1"
  grep -ohE "\\b($MCP)\\b" "$f" || true
  grep -q 'Context7' "$f" && printf '%s\n' resolve-library-id query-docs
  grep -q 'start every comment with `\[' "$f" && echo save_comment
  grep -q 'design doc link' "$f" && echo get_document
  grep -qi 'firecrawl' "$f" && printf '%s\n' firecrawl_search firecrawl_scrape
  true
}
# granted <agent> -> tool short names in its allowlist, one per line
granted() { sed -n 's/^tools: //p' "$here/agents/$1.md" | tr ',' '\n' | sed 's/^ *//; s/.*__//'; }
WRITES='^(save_issue|save_comment|save_document|PushNotification)$'

# Rules that grant writes only through workflow prose (no tool name): ticket moves and design docs.
writes_by_prose() {
  local f="$1"
  grep -qE '(set|move)[^.]*\*\*(In Progress|In Review|Needs Commander|Backlog|Done)\*\*|in \*\*Backlog\*\*' "$f" && echo save_issue
  grep -qE 'Create a Linear \*\*document\*\*' "$f" && echo save_document
  true
}

test_rules_fire() {
  local tmp; tmp="$(mktemp)"
  printf 'check current docs (Context7)\nstart every comment with `[X]`\nthe design doc link\nFirecrawl\nget_issue\n' >"$tmp"
  t [ "$(uses "$tmp" | sort -u | tr '\n' ' ')" = "firecrawl_scrape firecrawl_search get_document get_issue query-docs resolve-library-id save_comment " ]
  rm -f "$tmp"
}

test_every_skill_tool_is_granted() {
  for pair in $SKILL_AGENT; do
    skill="${pair%%:*}"; agent="${pair#*:}"
    have="$(granted "$agent")"
    for need in $(uses "$here/skills/$skill/SKILL.md" | sort -u); do
      grep -qxF "$need" <<<"$have" || { echo "  $agent lacks $need (used by /$skill)"; t false; continue; }
      t true
    done
  done
}

test_no_unneeded_write_tool() {
  for pair in $SKILL_AGENT; do
    skill="${pair%%:*}"; agent="${pair#*:}"; f="$here/skills/$skill/SKILL.md"
    needed="$( { uses "$f"; writes_by_prose "$f"; } | sort -u)"
    for w in $(granted "$agent" | grep -E "$WRITES" || true); do
      grep -qxF "$w" <<<"$needed" || { echo "  $agent has write tool $w that /$skill never uses"; t false; continue; }
      t true
    done
  done
}

# OPS-170: a Linear document-write tool can edit the "Factory settings" doc (mode and per-repo settings), and an
# allowlist cannot scope it to one doc. Only DOC_WRITERS may hold one; every other Linear-writing skill disallows it.
DOC_WRITERS="planner"
DOC_WRITE='(save|create|update|delete)_document|document(Create|Update|Delete)'
SAVE_DOC='mcp__8f1ebf74-6986-4ce7-9cf3-55e8686081db__save_document'
# doc_write_violations <root>: one line per agent or skill that grants a document-write tool it may not have.
doc_write_violations() {
  local r="$1" f name tools
  for f in "$r"/agents/*.md; do
    name="$(basename "$f" .md)"; [ "$name" = README ] && continue
    # Frontmatter only: the lines between the first two '---'.
    tools="$(awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit } NR > 1' "$f" | grep -E '^tools:' || true)"
    # Every agent, Planner too, needs an explicit allowlist: no tools: line means every session tool.
    [ -n "$tools" ] || { echo "agent $name has no tools: line (gets every tool)"; continue; }
    # A bare server name (or server wildcard) grants all of its tools, save_document included.
    tr ',' '\n' <<<"${tools#tools:}" | sed 's/^ *//; s/ *$//' | awk '/^mcp__/ { s = substr($0, 6); if (index(s, "__") == 0 || s ~ /__\*$/) f = 1 } END { exit !f }' \
      && { echo "agent $name grants a whole MCP server"; continue; }
    grep -qxF "$name" < <(tr ' ' '\n' <<<"$DOC_WRITERS") && continue
    grep -qE "$DOC_WRITE" <<<"$tools" && echo "agent $name grants a document-write tool"
  done
  for f in "$r"/skills/*/SKILL.md; do
    name="$(basename "$(dirname "$f")")"
    sed -n '/^---$/,/^---$/p' "$f" | grep -E '^allowed-tools:' | grep -qE "$DOC_WRITE" && echo "skill $name allows a document-write tool"
    # Inline skills run with the session's tools: Linear-writing ones other than /plan must disallow save_document.
    [ "$name" = plan ] && continue
    if sed -n '/^---$/,/^---$/p' "$f" | grep -qE '^  linear: write'; then
      sed -n '/^---$/,/^---$/p' "$f" | grep -E '^disallowed-tools:' | grep -qF "$SAVE_DOC" || echo "skill $name does not disallow save_document"
    fi
  done
  true
}

test_only_doc_writers_hold_document_tools() {
  local v; v="$(doc_write_violations "$here")"
  [ -z "$v" ] && t true || { echo "$v" | sed 's/^/  /'; t false; }
}

test_doc_write_lint_fires() {
  # The lint must catch each violation it exists for (fails without the rule).
  local r; r="$(mktemp -d)"; mkdir -p "$r/agents" "$r/skills/x" "$r/skills/y" "$r/skills/plan"
  printf -- '---\nname: recon\ntools: Read, %s\n---\n' "$SAVE_DOC" > "$r/agents/recon.md"
  printf -- '---\nname: planner\ntools: Read, %s\n---\n' "$SAVE_DOC" > "$r/agents/planner.md"
  printf -- '---\nname: x\nallowed-tools: mcp__linear__update_document\nmetadata:\n  linear: write\ndisallowed-tools: %s\n---\n' "$SAVE_DOC" > "$r/skills/x/SKILL.md"
  printf -- '---\nname: y\ndisallowed-tools: Write\nmetadata:\n  linear: write\n---\n' > "$r/skills/y/SKILL.md"
  printf -- '---\nname: plan\nmetadata:\n  linear: write\n---\n' > "$r/skills/plan/SKILL.md"
  # No tools: line = every session tool, save_document included (Sentinel round 1); a whole MCP server grants it too.
  printf -- '---\nname: bare\ndescription: no tools line\n---\ntools: Read\n' > "$r/agents/bare.md"
  printf -- '---\nname: wide\ntools: Read, mcp__8f1ebf74-6986-4ce7-9cf3-55e8686081db\n---\n' > "$r/agents/wide.md"
  printf -- '---\nname: star\ntools: Read, mcp__linear__*\n---\n' > "$r/agents/star.md"
  printf '# README, no frontmatter\n' > "$r/agents/README.md"
  t [ "$(doc_write_violations "$r" | sort | tr '\n' '|')" = "agent bare has no tools: line (gets every tool)|agent recon grants a document-write tool|agent star grants a whole MCP server|agent wide grants a whole MCP server|skill x allows a document-write tool|skill y does not disallow save_document|" ]
  rm -rf "$r"
}

test_planner_text_forbids_settings_doc() {
  for f in "$here/skills/plan/SKILL.md" "$here/agents/planner.md"; do
    t grep -qE 'Never (create, )?edit[^.]*"Factory settings"' "$f"
  done
}

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "agent-tools: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
