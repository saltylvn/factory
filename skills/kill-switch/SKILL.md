---
name: kill-switch
description: Factory kill switch. Use when the Commander says kill switch, stand down, stop all agents, pause the team, or resume / turn the kill switch off.
argument-hint: "[off | status | <reason>]"
disable-model-invocation: true
allowed-tools: Bash(bash ~/Builder/skills/kill-switch/scripts/kill-switch.sh:*)
metadata:
  team: special-ops
  queue: none
  agent-name: overwatch
  exempt-from-kill-switch-check: "true"
---

# /kill-switch

One flag file (`~/Builder/.kill-switch`) pauses every Special Ops agent. Each agent checks it as step 1 and exits before acting. The legacy flag `~/Builder/.stand-down` also counts as on (fail closed); `off` removes both.

Arguments: `$ARGUMENTS`

1. If the argument is `off`: run `bash ~/Builder/skills/kill-switch/scripts/kill-switch.sh off`.
2. If it is `status` or empty: run `bash ~/Builder/skills/kill-switch/scripts/kill-switch.sh status`.
3. Otherwise treat the whole argument as the reason: run `bash ~/Builder/skills/kill-switch/scripts/kill-switch.sh on "<reason>"`.
4. Reply with the script's output in one line. Do nothing else: no other commands, and no GitHub changes of your own (the script's own mirror comment, below, is the only one).

## What is mirrored to GitHub

The flag files are gitignored and live only on this Mac, so the read-only War Room cannot see them. `on` and `off` therefore also post one comment on the decision log issue GH-189, through the queue writer, as the Dispatcher App (the script gets the token itself; you never see or handle it):

- `on "<reason>"`: `[Commander] Kill switch on: <reason> since=<UTC time>`. The reason is cut to one line without control characters and at most 200 characters; the flag file keeps the whole reason. The post goes first (the writer refuses while a flag exists), so the flag appears after it: up to 5 seconds in the worst case, normally about a second.
- `off`: `[Commander] Kill switch off since=<UTC time>`, posted after the flag is removed. Run `off` again to re-send a post that failed; it posts even when the switch was already off.
- The local flag is the control; the comment is a report. If the post fails, hangs past 5 seconds, or the token is missing, the script prints one `warning:` line, still sets or removes the flag, and still exits 0. (If you interrupt it with Ctrl-C while it waits for the post, the post is stopped, the flag is already in the state you asked for, and it exits 130.) So the War Room can lag the real state, and it shows only "last reported", never a verified state. `check` and `status` never touch the network.
- Needs Homebrew's `bash` first on PATH and the Dispatcher App's token; without them you get the warning and nothing else. If the script printed a warning line, say so in your one-line reply.

The kill switch stops agents at their next check; it does not kill a step already running. Stop a running session from the app if needed.
