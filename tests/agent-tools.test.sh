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

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "agent-tools: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
