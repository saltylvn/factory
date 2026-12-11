#!/usr/bin/env bash
# Each headless agent's tool allowlist (agents/<agent>.md `tools:`) covers what its skills use,
# and grants no write tool its skills don't need. A skill "uses" a tool when its SKILL.md names
# it, or by these rules: Context7 -> resolve-library-id + query-docs; Firecrawl -> firecrawl_search/scrape.
# The work queue is GitHub (phase 6): agents read it with Bash (queue-github.sh) and never write it, so no
# queue-facing agent or skill file may name a Linear tool, and each says how it reads and what it emits.
# Usage: bash tests/agent-tools.test.sh   (/dispatch runs inline as Overwatch, so it has no row.)
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }

# skill -> agent that runs it headless
SKILL_AGENT="status-report:overwatch plan:planner breach:breacher sentinel:sentinel recon:recon"
MCP='resolve-library-id|query-docs|firecrawl_search|firecrawl_scrape|PushNotification'

# uses <skill.md> -> tool short names the skill needs, one per line
uses() {
  local f="$1"
  grep -ohE "\\b($MCP)\\b" "$f" || true
  grep -q 'Context7' "$f" && printf '%s\n' resolve-library-id query-docs
  grep -qi 'firecrawl' "$f" && printf '%s\n' firecrawl_search firecrawl_scrape
  true
}
# granted <agent> -> tool short names in its allowlist, one per line
granted() { sed -n 's/^tools: //p' "$here/agents/$1.md" | tr ',' '\n' | sed 's/^ *//; s/.*__//'; }
WRITES='^(save_issue|save_comment|save_document|PushNotification)$'   # a Linear write tool is never needed any more

test_rules_fire() {
  local tmp; tmp="$(mktemp)"
  printf 'check current docs (Context7)\nFirecrawl\nPushNotification\nget_issue\n' >"$tmp"
  t [ "$(uses "$tmp" | LC_ALL=C sort -u | tr '\n' ' ')" = "PushNotification firecrawl_scrape firecrawl_search query-docs resolve-library-id " ]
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
    needed="$(uses "$f" | sort -u)"
    for w in $(granted "$agent" | grep -E "$WRITES" || true); do
      grep -qxF "$w" <<<"$needed" || { echo "  $agent has write tool $w that /$skill never uses"; t false; continue; }
      t true
    done
  done
}

# OPS-170: a Linear document-write tool can edit the "Factory settings" doc (mode and per-repo settings), and an
# allowlist cannot scope it to one doc. The AGENT half (only planner holds one; no tools: line; whole-server grants)
# moved to tests/duties.test.sh (OPS-172) so each rule has one owner. This is the SKILL half: every Linear-writing
# skill other than /plan disallows save_document, and no skill allows a document-write tool.
DOC_WRITE='(save|create|update|delete)_document|document(Create|Update|Delete)'
SAVE_DOC='mcp__8f1ebf74-6986-4ce7-9cf3-55e8686081db__save_document'
# doc_write_violations <root>: one line per skill that grants a document-write tool it may not have.
doc_write_violations() {
  local r="$1" f name
  for f in "$r"/skills/*/SKILL.md; do
    name="$(basename "$(dirname "$f")")"
    sed -n '/^---$/,/^---$/p' "$f" | grep -E '^allowed-tools:' | grep -qE "$DOC_WRITE" && echo "skill $name allows a document-write tool"
    # Inline skills run with the session's tools: Linear-writing ones other than /plan must disallow save_document.
    # Phase 6 (the switch): a skill whose front matter names no Linear tool any more (the GitHub queue) has nothing to disallow.
    [ "$name" = plan ] && continue
    if sed -n '/^---$/,/^---$/p' "$f" | grep -qE '^  linear: write' && sed -n '/^---$/,/^---$/p' "$f" | grep -qF 'mcp__8f1ebf74'; then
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
  local r; r="$(mktemp -d)"; mkdir -p "$r/skills/x" "$r/skills/y" "$r/skills/z" "$r/skills/plan"
  printf -- '---\nname: x\nallowed-tools: mcp__linear__update_document\nmetadata:\n  linear: write\ndisallowed-tools: %s\n---\n' "$SAVE_DOC" > "$r/skills/x/SKILL.md"
  printf -- '---\nname: y\nallowed-tools: mcp__8f1ebf74-6986-4ce7-9cf3-55e8686081db__save_issue\ndisallowed-tools: Write\nmetadata:\n  linear: write\n---\n' > "$r/skills/y/SKILL.md"
  printf -- '---\nname: z\ndisallowed-tools: Write\nmetadata:\n  linear: write\n---\n' > "$r/skills/z/SKILL.md"   # GitHub queue: no Linear tool, nothing to disallow
  printf -- '---\nname: plan\nmetadata:\n  linear: write\n---\n' > "$r/skills/plan/SKILL.md"
  t [ "$(doc_write_violations "$r" | sort | tr '\n' '|')" = "skill x allows a document-write tool|skill y does not disallow save_document|" ]
  rm -rf "$r"
}

test_planner_text_forbids_settings_doc() {
  for f in "$here/skills/plan/SKILL.md" "$here/agents/planner.md"; do
    t grep -qE 'Never (create, )?edit[^.]*"Factory settings"' "$f"
  done
}

# ---- The work queue is GitHub (phase 6): the queue-facing agents and skills name no Linear tool, read through
# queue-github.sh and emit their writes as QUEUE lines for the caller (a subagent can never write the queue).
# Prompt files: the agent definitions and every skill brief of Breacher, Sentinel (and its Teams) and Recon.
QUEUE_AGENTS="breacher sentinel sentinel-team recon planner overwatch"
queue_prompts() { # <root>
  local a; for a in $QUEUE_AGENTS; do printf '%s\n' "$1/agents/$a.md"; done
  printf '%s\n' "$1/skills/breach/SKILL.md" "$1/skills/sentinel/SKILL.md" "$1/skills/sentinel/team.md" "$1/skills/recon/SKILL.md"
}
LINEAR_TOOLS_RE='\b(list_issues|get_issue|save_issue|save_comment|list_comments|get_document|save_document|list_documents|list_projects|list_issue_labels|list_issue_statuses)\b'
# linear_left <root>: file:line of every Linear connector id or tool name in a queue-facing file (scripts included).
linear_left() {
  local r="$1" f
  { queue_prompts "$r"; find "$r/skills/breach" "$r/skills/sentinel" "$r/skills/recon" -type f; } | sort -u | while IFS= read -r f; do
    [ -f "$f" ] && grep -nE "8f1ebf74|$LINEAR_TOOLS_RE" "$f" | sed "s|^|${f#"$r"/}:|" || true
  done
  true
}
# old_ids_left <root>: the team's old ticket ids and the word Linear in a prompt (provenance in script comments is fine).
old_ids_left() {
  local f
  queue_prompts "$1" | while IFS= read -r f; do
    [ -f "$f" ] && grep -nE '\b(OPS|SLTY)-[0-9N]+\b|\bLinear\b|linear\.app' "$f" | sed "s|^|${f#"$1"/}:|" || true
  done
  true
}
test_no_linear_tool_left() {
  local v; v="$(linear_left "$here")"
  [ -z "$v" ] && t true || { echo "$v" | sed 's/^/  /'; t false; }
}
test_no_old_ticket_ids_in_prompts() {
  local v; v="$(old_ids_left "$here")"
  [ -z "$v" ] && t true || { echo "$v" | sed 's/^/  /'; t false; }
}
test_linear_lint_fires() {
  local r; r="$(mktemp -d)"; mkdir -p "$r/agents" "$r/skills/breach" "$r/skills/sentinel" "$r/skills/recon"
  printf -- '---\ntools: Bash, mcp__8f1ebf74-6986-4ce7-9cf3-55e8686081db__get_issue\n---\nOPS-12 on Linear\n' > "$r/agents/breacher.md"
  printf 'call save_comment\n' > "$r/skills/recon/SKILL.md"
  t [ "$(linear_left "$r" | wc -l | tr -d ' ')" -eq 2 ]
  t [ "$(old_ids_left "$r" | wc -l | tr -d ' ')" -eq 1 ]
  rm -rf "$r"
}
# Every agent that reads a ticket does it through `queue-github.sh show` (or `trail`), and says it never writes the queue.
test_agents_read_through_the_adapter() {
  local f
  for f in skills/breach/SKILL.md skills/sentinel/SKILL.md skills/sentinel/team.md skills/recon/SKILL.md; do
    t grep -q 'queue-github\.sh show GH-' "$here/$f"
  done
  t grep -q 'queue-github\.sh' "$here/agents/overwatch.md"
  for f in agents/overwatch.md agents/planner.md agents/sentinel-team.md; do t grep -qi 'never write' "$here/$f"; done
}
# The QUEUE lines a prompt shows use only real states and a key the writer accepts (^[A-Za-z0-9._:-]{1,80}$ once
# every <placeholder> is filled in).
QUEUE_STATES='backlog todo in-progress in-review needs-commander done canceled'
queue_line_violations() { # <file>...
  local f l st key
  for f in "$@"; do
    [ -f "$f" ] || continue
    while IFS= read -r l; do
      st="${l#QUEUE move GH-<n> }"; [[ "$st" == '<'*'>' ]] && continue   # the format line names the slot, not a state
      grep -qxF "$st" < <(tr ' ' '\n' <<<"$QUEUE_STATES") || echo "${f#"$here"/}: bad QUEUE move state '$st'"
    done < <(grep -oE 'QUEUE move GH-<n> ([A-Za-z-]+|<[^>]*>)' "$f" || true)
    while IFS= read -r l; do
      key="$(sed -E 's/^QUEUE comment GH-<n> //; s/<[^>]*>/x/g' <<<"$l")"
      [[ "$key" =~ ^[A-Za-z0-9._:-]{1,80}$ ]] || echo "${f#"$here"/}: bad QUEUE comment key '$key'"
    done < <(grep -oE 'QUEUE comment GH-<n> ([^ `<]|<[^>]*>)+' "$f" || true)
  done
  true
}
test_queue_lines_are_valid() {
  local v; v="$(queue_line_violations "$here/skills/breach/SKILL.md" "$here/skills/sentinel/SKILL.md" "$here/skills/recon/SKILL.md" "$here/agents/planner.md")"
  [ -z "$v" ] && t true || { echo "$v" | sed 's/^/  /'; t false; }
  # Builders of the queue lines must show them: Breacher moves a ticket in review through the caller, Sentinel hands over, Recon comments.
  t grep -q 'QUEUE move GH-<n> in-review' "$here/skills/breach/SKILL.md"
  t grep -q 'QUEUE move GH-<n> needs-commander' "$here/skills/sentinel/SKILL.md"
  t grep -q 'QUEUE comment GH-<n> ' "$here/skills/breach/SKILL.md"
  t grep -q 'QUEUE comment GH-<n> ' "$here/skills/sentinel/SKILL.md"
  t grep -q 'QUEUE comment GH-<n> ' "$here/skills/recon/SKILL.md"
}
test_queue_line_lint_fires() {
  local d f; d="$(mktemp -d)"; f="$d/x.md"
  printf 'QUEUE move GH-<n> in-review\nQUEUE comment GH-<n> breacher-build-<pr>\n' > "$f"; t [ -z "$(queue_line_violations "$f")" ]
  printf 'QUEUE move GH-<n> In Review\n' > "$f"; t [ -n "$(queue_line_violations "$f")" ]
  printf 'QUEUE move GH-<n> reviewing\n' > "$f"; t [ -n "$(queue_line_violations "$f")" ]
  printf 'QUEUE comment GH-<n> bad/key\n' > "$f"; t [ -n "$(queue_line_violations "$f")" ]
  rm -rf "$d"
}

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "agent-tools: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
