#!/usr/bin/env bash
# Phase 6, step 5 (the switch): the skills that reach the work queue do it through two scripts only. Reads go through
# skills/dispatch/scripts/queue-github.sh, writes through queue-github-write.sh, and only the three skills that run inline
# in the Commander's session (/plan, /approve, /reason) may name the writer. No Linear tool, id or team survives in them.
# Covers: plan approve reason status-report sitrep stand-down kill-switch, agents/README.md, agent-comms.md, modes.md.
# Usage: bash tests/skills-queue.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
no() { ! "$@"; }
# Patterns are written with one letter in a bracket, so a sweep for the stale words does not match this file.
TOOLS='mcp__8f1e[b]f74|list_[i]ssues|get_[i]ssue|save_[i]ssue|save_[c]omment|list_[c]omments|save_[d]ocument|get_[d]ocument|list_[p]rojects|list_issue_[l]abels|1efec[5]75'
IDS='OPS-[0-9N]|SLTY-[0-9N]'
skills="plan approve reason status-report sitrep stand-down kill-switch"
writers="plan approve reason"

test_no_linear_tools_in_skills() {
  local s f
  for s in $skills; do
    for f in "$here/skills/$s/SKILL.md" "$here"/skills/"$s"/scripts/*; do
      [ -f "$f" ] || continue
      t no grep -qE "$TOOLS" "$f"
    done
    t no grep -qE "$IDS" "$here/skills/$s/SKILL.md"
    [ "$s" = approve ] || t no grep -qw 'Linear' "$here/skills/$s/SKILL.md"
  done
}
test_no_linear_tools_in_docs() {
  local f
  for f in agents/README.md playbook/patterns/agent-comms.md playbook/patterns/modes.md scripts/lint-skills.sh; do
    t no grep -qE "$TOOLS" "$here/$f"
  done
}

# Only the inline, Commander-run skills name the writer; the read-only ones never do. One exception since phase 7 (S4): the
# kill-switch SCRIPT (not its SKILL.md, which says "queue writer") posts the on/off report on the decision log issue through it.
test_only_inline_skills_name_the_writer() {
  local s f
  for s in $skills; do
    case " $writers " in
      *" $s "*) t grep -qF 'queue-github-write.sh' "$here/skills/$s/SKILL.md" ;;
      *) for f in "$here/skills/$s/SKILL.md" "$here"/skills/"$s"/scripts/*; do
           [ -f "$f" ] || continue
           [ "$s" = kill-switch ] && [ "$f" = "$here/skills/kill-switch/scripts/kill-switch.sh" ] && continue   # the one script that may (checked below)
           t no grep -qF 'queue-github-write' "$f"
         done ;;
    esac
  done
}
test_only_the_kill_switch_script_posts_through_the_writer() {
  local f n
  t grep -qF 'queue-github-write.sh' "$here/skills/kill-switch/scripts/kill-switch.sh"
  t grep -qF ' comment ' "$here/skills/kill-switch/scripts/kill-switch.sh"                       # it only comments; it never moves or creates
  t no grep -qE 'queue-github-write[^ ]* +(move|create|block|setup)' "$here/skills/kill-switch/scripts/kill-switch.sh"
  for f in "$here"/skills/*/scripts/*; do
    [ -f "$f" ] || continue
    case "$f" in "$here"/skills/dispatch/scripts/*|"$here"/skills/kill-switch/scripts/kill-switch.sh) continue ;; esac
    n="$(basename "$(dirname "$(dirname "$f")")")"
    case " $writers " in *" $n "*) continue ;; esac
    t no grep -qF 'queue-github-write' "$f"
  done
}
test_declared_queue_use() {
  local s want
  for s in $skills; do
    case "$s" in plan|approve|reason) want='write' ;; status-report|sitrep) want='read' ;; *) want=none ;; esac
    t grep -qx "  queue: $want" "$here/skills/$s/SKILL.md"
  done
}

# /status-report reads the queue with the adapter's read operations and nothing else.
sr="$here/skills/status-report/SKILL.md"
test_status_report_reads_through_the_adapter() {
  # GH-232: the reads moved into the one-call start, which uses only the adapter's read operations.
  local ss="$here/skills/status-report/scripts/status-start.sh"
  t grep -qF 'status-report/scripts/status-start.sh' "$sr"
  t grep -qF '"$q" snapshot' "$ss"; t grep -qF '"$q" tickets needs-commander' "$ss"; t grep -qF '"$q" trail "$id"' "$ss"; t grep -qF '"$q" show "$id"' "$ss"
  t grep -qF 'q="$root/skills/dispatch/scripts/queue-github.sh"' "$ss"; t no grep -qE 'gh (api|issue)|queue-github-write' "$ss"
  t grep -qF 'kill-switch.sh check' "$sr"; t grep -qF 'Never merge, comment, change a status' "$sr"
  t no grep -qE 'Bash\(gh (api|issue)' "$sr"
}
test_sitrep_stays_an_alias() {
  t grep -q '^name: sitrep$' "$here/skills/sitrep/SKILL.md"; t grep -qF 'skills/status-report/SKILL.md' "$here/skills/sitrep/SKILL.md"
  t [ "$(wc -l < "$here/skills/sitrep/SKILL.md")" -le 20 ]
}
test_stand_down_stays_an_alias() {
  t grep -qF 'skills/kill-switch/SKILL.md' "$here/skills/stand-down/SKILL.md"; t grep -qF 'exempt-from-kill-switch-check' "$here/skills/stand-down/SKILL.md"
  t grep -qF 'exempt-from-kill-switch-check' "$here/skills/kill-switch/SKILL.md"
  t grep -qF 'What is mirrored to GitHub' "$here/skills/kill-switch/SKILL.md"      # S4: on/off post one report comment; nothing else on GitHub
  t grep -qx '  queue: none' "$here/skills/kill-switch/SKILL.md"                      # the skill itself reads and writes no ticket
}

# /plan runs inline: it asks, waits for approval, then writes a file and Backlog tickets through the writer.
pl="$here/skills/plan/SKILL.md"
test_plan_writes_backlog_tickets_only() {
  t grep -qF 'queue-github-write.sh create plan-' "$pl"; t grep -qF 'queue-github-write.sh block GH-' "$pl"
  t grep -qF '"state:backlog"' "$pl"; t grep -qF 'jq -n' "$pl"
  t no grep -qE 'queue-github-write.sh move|"state:todo"|state:todo' "$pl"          # only /approve or Express auto-approve moves to Todo
  t grep -qE 'Never (create, )?edit[^.]*"Factory settings"' "$pl"
  t grep -qF 'ops/factory-settings.md' "$pl"
  t grep -qF 'wait' "$pl"                                                            # waits for the Commander's approval of the design
  t grep -qF 'kill-switch.sh check' "$pl"; t grep -qF 'agent-comms.md' "$pl"
  t no grep -qE '^disallowed-tools:.*\bWrite\b' "$pl"                                # the design doc is a file, so Write is allowed ...
  t grep -qE '^disallowed-tools:.*\bEdit\b' "$pl"                                    # ... Edit is not
  t grep -qE '^disallowed-tools:.*Bash\(git push:\*\)' "$pl"
}

# The shared docs describe the new flow.
ac="$here/playbook/patterns/agent-comms.md"
test_agent_comms_describes_the_switch() {
  t grep -qF 'Dispatcher' "$ac"; t grep -qF 'QUEUE move GH-' "$ac"; t grep -qF 'QUEUE comment GH-' "$ac"
  t grep -qF '[Planner]' "$ac"; t grep -qF 'Needs Commander:' "$ac"; t grep -qF 'Suggested reason:' "$ac"
  t grep -qF 'Round N/3' "$ac"; t no grep -qiE 'agent label' "$ac"
}

# /dispatch applies an agent's QUEUE lines only inside a per-agent allowlist, and a comment only under that agent's own
# sign-off (Sentinel round 1 finding 2, PR #138): the rules live in the skill itself, not only in agent-comms.md.
ds="$here/skills/dispatch/SKILL.md"
after_agent() { grep -F '**After each Agent returns.**' "$ds"; }
test_dispatch_limits_the_moves_an_agent_may_emit() {
  local p; p="$(after_agent)"
  t [ -n "$p" ]
  t grep -qF 'Breacher: `in-review` or `needs-commander`' <<<"$p"
  t grep -qF 'Sentinel and Recon: `needs-commander`' <<<"$p"
  t grep -qF 'never `todo`, `backlog`, `done` or `canceled`' <<<"$p"
  t grep -qF 'skip any other move and say so in the run summary' <<<"$p"
}
test_dispatch_refuses_comments_signed_for_someone_else() {
  local p; p="$(after_agent)"
  t grep -qF "starts with that agent's own tag" <<<"$p"
  t grep -qF '`[Breacher]`, `[Sentinel]` or `[Recon]`' <<<"$p"
  t grep -qF 'never one signed `[Commander]` or by another agent' <<<"$p"
}
# The dispatch skill's allowlist matches what each agent's own skill says it emits.
test_the_allowlist_covers_what_each_agent_emits() {
  local s st
  for s in breach sentinel recon; do
    for st in $(grep -o 'QUEUE move GH-<n> [a-z-]*' "$here/skills/$s/SKILL.md" | awk '{print $4}' | sort -u); do
      case "$s:$st" in breach:in-review|breach:needs-commander|sentinel:needs-commander|recon:needs-commander) t true ;; *) t false ;; esac
    done
  done
}
# The skills index uses the new ticket ids.
test_skills_readme_uses_gh_ids() {
  t no grep -qE '^- `/[a-z-]+ (OPS|SLTY)-' "$here/skills/README.md"
  t grep -qF '`/approve GH-N' "$here/skills/README.md"
}
# The two dispatch scripts that validate a ticket id name the new format in their messages.
test_ticket_id_messages_say_gh() {
  t no grep -qE 'OPS-(N|61)' "$here/skills/dispatch/scripts/decision.sh"
  t no grep -qF '<OPS-N>' "$here/skills/dispatch/scripts/fix-ledger.sh"
}

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "skills-queue: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
