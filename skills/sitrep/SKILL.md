---
name: sitrep
description: Deprecated alias for /status-report (Overwatch's status report). Use only when the Commander or a scheduled task runs /sitrep.
disable-model-invocation: true
context: fork
agent: overwatch
background: false
metadata:
  team: special-ops
  linear: read
  agent-name: overwatch
---

# /sitrep (deprecated alias)

`/sitrep` is now `/status-report`. This alias stays for one release, then is removed.

Follow `~/Builder/skills/status-report/SKILL.md` exactly, every step, starting with its kill switch check (`bash ~/Builder/skills/kill-switch/scripts/kill-switch.sh check`). Use the scripts in `~/Builder/skills/status-report/scripts/`. The report is the same as `/status-report`'s.
