# Lessons loop (rule of two)

A mistake seen twice becomes a rule, so the Factory does not pay for it a third time.

1. **Spot:** the status report's `REPEATS` section (`skills/status-report/scripts/repeats.sh`) lists each Sentinel finding category seen in 2+ PRs in the last 30 days, with the PRs.
2. **Plan:** the Commander runs `/plan` for that repeat. Planner writes **one** ticket whose fix is a rule, and links the PRs that showed the repeat.
3. **The rule**, in order of preference:
   - a `scripts/check.sh` check (with a test in `tests/`) when it can be automated: it runs on every PR and cannot be forgotten;
   - a line in the skill the agent follows (`skills/<name>/SKILL.md`);
   - a line in the repo's `CLAUDE.md`.
4. **Record:** the same PR adds a `playbook/lessons.md` entry, `- YYYY-MM-DD — <project> — <lesson> — <what I'll do differently>`, newest first. `scripts/lessons-format.sh` (a `check.sh` step) enforces the format.

## Intervention reasons
A reason (`playbook/patterns/accountability.md`) other than `deliberate-approval` seen 3+ times in 30 days on Commander interventions → the Commander runs `/plan` for a fix (a rule, a skill line or a context doc), as in steps 2–4 above. `deliberate-approval` is a gate kept on purpose, not a defect.

Lessons noticed outside `REPEATS` (a surprise in a tool, a review comment) can go straight to `lessons.md`; turn them into a rule when they repeat.
