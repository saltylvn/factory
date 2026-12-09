# Sentinel runs on Sonnet (2026-12-09, OPS-235)

**Decision (Commander, 2026-12-09):** the reviewer agents `agents/sentinel.md` and `agents/sentinel-team.md` run on Sonnet (`model: sonnet`), with no per-run override.

**History:** the reviewer had stayed on Opus until a Sonnet eval could confirm review quality.

**Still wanted:** the Sonnet eval (OPS-185, calibration gate) to confirm Sentinel's quality on Sonnet. Enforced by `tests/agent-models.test.sh`.
