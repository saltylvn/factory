# Threat model: the Factory (v1)

One page. For each threat: what goes wrong, the control that stops it, where the control lives, and the test that proves it.
The honest rule: the guard hook is a deny-list (it will have gaps). The boundaries are the scrubbed token scripts, one-repo App tokens, the caller allowlist, the registry check against GitHub main, and the attest job on GitHub's servers.
But agents share one macOS user, so the local boundaries (T2) stop mistakes and casual misuse, not a determined agent: those cases are covered by detection (verify-actors, attest), not prevention. See Known gaps.
Status words: **on** = enforced today; **built, off** = built and tested but switched on only at the cutover.

| # | Threat | Control | Where | Proof | Status |
| --- | --- | --- | --- | --- | --- |
| T1 | A compromised or confused agent runs a dangerous command (force-push, delete, write to the main checkout) | Guard hook on every tool call, with a rule set per role; least privilege | `scripts/agent-guard.sh` | `tests/agent-guard.test.sh` (5000+ checks, negative controls) | on |
| T2 | An agent mints or reads a token it should not have (e.g. the Sentinel merging, the builder reviewing) | Token script allows only named callers per role; one-repo, hour-long App tokens; scrubbed PATH and env | `scripts/app-token.sh` | `tests/identities.test.sh` and the guard tests | on, with local limits (issues #124, #126) |
| T3 | An agent changes the guard's own env overrides (`FACTORY_TESTING`, `FACTORY_*`, `GH_TOKEN`) to weaken a check | Guard blocks setting them (assignments, `read`, `let`, arithmetic, brace-built names, interpreters) | `scripts/agent-guard.sh` | guard tests (#114) | on; interpreter and script-file dodges are known limits, covered by T2 |
| T4 | A prompt-injected ticket or scraped page tells an agent to act outside its ticket | Role rule sets; risky paths always come to the Commander; web content is treated as data; escalation instead of acting | guard, `ops/risky-paths.txt`, skill text | drill (SLTY-77) will plant one on purpose | partly on; proven by the drill |
| T5 | A forged review or a forged "Sentinel" comment makes the gate pass | Strict gate counts only a review by the registry's Sentinel App user id, on the exact head commit. Sentinel's verdict is posted through `skills/sentinel/scripts/review.sh` with the Sentinel App token, bound to the reviewed commit (#121) | `skills/dispatch/scripts/merge-gate.sh`, `ops/identities.tsv` | `tests/merge-gate.test.sh` (1100+ checks) | built, off |
| T6 | The registry is tampered with locally so a wrong id passes | Registry files must equal GitHub main (trust-check), ids must be numeric, checked in a scrubbed subshell | `scripts/trust-check.sh`, merge gate | merge-gate tests (#115) | built, off |
| T7 | The party that benefits checks itself (the builder reports its own authorship) | Attest job re-reads authors on GitHub's servers | `.github/workflows/attest.yml`, `scripts/attest.sh` | `tests/attest.test.sh` | report-only |
| T8 | A stolen App private key | Keys live only in `~/.config/factory` (mode 600), never in the repo or logs; tokens last under an hour and cover one repo; each key can only do its role | `scripts/app-token.sh` | runbook R1 (rotate in under 15 minutes) | on; rotation drilled in R1 |
| T9 | Agents run away (cost, loops, flood of PRs) | Daily caps, 3-round review cap, kill switch, bounded fix attempts | dispatch caps, `.kill-switch` | `tests/dispatch-caps.test.sh`, `tests/kill-switch.test.sh` | on |
| T10 | A bad merge reaches main | CI plus review; the gate holds on any doubt (fail closed); revert is one PR | merge gate, runbook R2 | runbook R2 | on / built, off |
| T11 | Loss of the Mac | Everything is in git except the App keys and `~/.config/factory`; a rebuild from the repo is scripted | `scripts/bootstrap.sh`, runbook R3 | runbook R3 | on |
| T12 | Free-tier limits hit silently (Actions minutes, issue limits) | Hold and tell the Commander near the limit; CI timeout set to 15 minutes | SLTY-274 (not built) | none yet | gap, tracked |

## Known gaps (not hidden)
- Agents on the same macOS user can reach the review script through a script file (#124; the real fix is to keep the Sentinel key off the Mac, for example posting from GitHub Actions), and can replace `gh` or `bash` in a folder they can write and capture an App token (#126). Until fixed, these are caught by detection (verify-actors, attest), not prevented.
- The guard reads text, so a command built at run time is not seen: a variable or substitution as the command word, or a glob that expands to a name. Closed with #122: quoted command words, path-qualified tools, git's dashed programs (`git-push`) and `rm logs/x`. Still missed, by design of a text match: brace-built command words (`{git,push}`) and odd path spellings (#128).
- After #121 new Sentinel verdicts come from `factory-sentinel-agent[bot]`, so the legacy gate (which reads `MERGE_GATE_REVIEWER`) will not count them. Safe only because the gate is off until the cutover.
- Guard bypasses by writing a script file, or by string tricks inside an interpreter, are not blocked by text rules; T2 is the real wall.
- AC5 (launching the token scripts in a privileged mode) is undecided.
- Nothing is switched on in strict mode until the cutover; until then T5 to T7 are tested, not enforced.
- No alert fires today for a red main; see `playbook/runbooks.md` (alerts) for the four events to wire up.
