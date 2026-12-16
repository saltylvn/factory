#!/usr/bin/env bash
# The CI entry point for the `check` job (GH-178, Speed 4): the full suite, or only the affected tests on a low-risk pull request.
# Usage: bash scripts/ci-check.sh
# Env (set from the workflow's own context, never from user text): EVENT (github.event_name), BASE_REF (github.base_ref),
#   REPO (owner/repo), PR_NUMBER, GH_TOKEN (read-only; `gh` reads the PR's file list).
#
# Full suite (`bash scripts/check.sh`): any event but a pull request (push to main), a risky PR, and every doubt.
# Only the affected tests (`bash scripts/check.sh --changed origin/<base>`): a pull request that risk-check.sh calls low.
# "Risky" is not decided here. The judge is skills/dispatch/scripts/risk-check.sh with ops/risky-paths.txt, the same rule the
# merge gate uses; this script only asks it, and treats exit 1 (risky), exit 2 (error) and anything else as risky.
# The judge and its list come from the BASE branch (git archive), so a PR that weakens risk-check.sh or the list cannot judge
# itself low-risk. The workflow checks out full history (fetch-depth: 0) so origin/<base> exists.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2

# The checks never see the workflow's inputs: tests that stub gh or test this script must not inherit the job's token or event.
clean=(env -u GH_TOKEN -u EVENT -u BASE_REF -u REPO -u PR_NUMBER)
full() { echo "ci-check: full suite ($1)"; [[ -z "${judge:-}" ]] || rm -rf "$judge"; exec "${clean[@]}" bash scripts/check.sh; }   # exec skips the EXIT trap

[[ "${EVENT:-}" == pull_request ]] || full "event is ${EVENT:-unset}, not a pull request"
[[ "${BASE_REF:-}" =~ ^[A-Za-z0-9._/-]+$ && "${BASE_REF:-}" != -* ]] || full "unusable base branch name"
[[ "${PR_NUMBER:-}" =~ ^[0-9]+$ ]] || full "unusable pull request number"
[[ "${REPO:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || full "unusable repository name"
base="origin/$BASE_REF"
git rev-parse --verify -q "$base^{commit}" >/dev/null 2>&1 || full "$base is not fetched"

judge="$(mktemp -d "${TMPDIR:-/tmp}/ci-check.XXXXXX")" || full "no temp folder"
trap 'rm -rf "$judge"' EXIT
git archive "$base" skills/dispatch/scripts/risk-check.sh ops/risky-paths.txt 2>/dev/null | tar -x -C "$judge" 2>/dev/null \
  && [[ -f "$judge/skills/dispatch/scripts/risk-check.sh" && -f "$judge/ops/risky-paths.txt" ]] \
  || full "risk-check.sh or ops/risky-paths.txt is not on $base"

verdict="$(FACTORY_ROOT="$judge" bash "$judge/skills/dispatch/scripts/risk-check.sh" "$REPO" "$PR_NUMBER" 2>/dev/null)"; rc=$?
reason="$(sed -n 's/^REASON=//p' <<<"$verdict" | head -n 1)"
if [[ "$rc" -ne 0 ]] || ! grep -qx 'RISK=low' <<<"$verdict"; then
  full "risk-check says risky or failed (exit $rc${reason:+: $reason})"
fi

rm -rf "$judge"; trap - EXIT
echo "ci-check: low-risk pull request ($reason); running only the tests the change affects"
exec "${clean[@]}" bash scripts/check.sh --changed "$base"
