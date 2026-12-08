---
name: stand-down
description: Deprecated alias for /kill-switch (kept for one release). Use when the Commander runs /stand-down.
argument-hint: "[off | status | <reason>]"
disable-model-invocation: true
allowed-tools: Bash(bash ~/Builder/skills/kill-switch/scripts/kill-switch.sh:*)
metadata:
  team: special-ops
  linear: none
  agent-name: overwatch
  exempt-from-kill-switch-check: "true"
---

# /stand-down (deprecated)

`/stand-down` is now `/kill-switch`. Follow `~/Builder/skills/kill-switch/SKILL.md` exactly with the same arguments (`$ARGUMENTS`), and add one line to the reply: "`/stand-down` is deprecated; use `/kill-switch`."
