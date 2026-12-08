---
name: good-skill
description: A fixture skill that uses every kind of reference the linter resolves. Use in tests only.
license: MIT
compatibility: Requires bash and jq
argument-hint: "[arg]"
disable-model-invocation: true
allowed-tools: Bash(jq:*) Read
metadata:
  team: fixtures
  version: "1.0"
---
Run `bash scripts/run.sh` (skill-relative), read [the reference](references/REFERENCE.md),
then follow `~/Builder/playbook/patterns/notes.md` and `skills/minimal/SKILL.md` (repo paths).
Placeholders such as `~/Builder/playbook/<topic>.md` and runtime paths such as
`~/Builder/projects/INDEX.md` or [the docs](https://agentskills.io/specification) are not checked.
