---
name: kill-switch
description: Factory kill switch. Use when the Commander says kill switch, stand down, stop all agents, pause the team, or resume / turn the kill switch off.
argument-hint: "[off | status | <reason>]"
disable-model-invocation: true
allowed-tools: Bash(bash ~/Builder/skills/kill-switch/scripts/kill-switch.sh:*)
metadata:
  team: special-ops
  linear: none
  agent-name: overwatch
  exempt-from-kill-switch-check: "true"
---

# /kill-switch

One flag file (`~/Builder/.kill-switch`) pauses every Special Ops agent. Each agent checks it as step 1 and exits before acting. The legacy flag `~/Builder/.stand-down` also counts as on (fail closed); `off` removes both.

Arguments: `$ARGUMENTS`

1. If the argument is `off`: run `bash ~/Builder/skills/kill-switch/scripts/kill-switch.sh off`.
2. If it is `status` or empty: run `bash ~/Builder/skills/kill-switch/scripts/kill-switch.sh status`.
3. Otherwise treat the whole argument as the reason: run `bash ~/Builder/skills/kill-switch/scripts/kill-switch.sh on "<reason>"`.
4. Reply with the script's output in one line. Do nothing else: no other commands, no Linear or GitHub changes.

The kill switch stops agents at their next check; it does not kill a step already running. Stop a running session from the app if needed.
