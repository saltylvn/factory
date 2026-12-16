#!/usr/bin/env bash
# The same checks CI runs. Usage: bash scripts/check.sh [--changed <base>]
#   --changed <base>  step 6 runs only the script tests the change from <base> affects (scripts/affected-tests.sh reads
#                     ops/test-map.tsv); every other step runs as usual. Anything it cannot decide, and any failure of the
#                     selector, runs every test (fail closed). No flag: every test, as CI runs on main. (GH-178)
set -euo pipefail
cd "$(dirname "$0")/.."
changed_base=""; want_base=0
for a in "$@"; do
  if (( want_base )); then
    [[ "$a" != -* && "$a" =~ ^[A-Za-z0-9._/@^~{}+-]+$ ]] || { echo "check.sh: --changed needs a base ref, got: $a" >&2; exit 2; }
    changed_base="$a"; want_base=0; continue
  fi
  case "$a" in
    --changed) want_base=1 ;;
    *) echo "check.sh: unknown argument: $a" >&2; echo "usage: bash scripts/check.sh [--changed <base>]" >&2; exit 2 ;;
  esac
done
(( ! want_base )) || { echo "check.sh: --changed needs a base ref" >&2; echo "usage: bash scripts/check.sh [--changed <base>]" >&2; exit 2; }
# Local runs share one Mac: hold one of CHECK_SLOTS machine-wide slots (default 3) for the whole run.
# CI has its own runner; CHECK_SLOT_HELD marks the re-run inside the slot. (SLTY-270)
if [[ -z "${CI:-}" && -z "${CHECK_SLOT_HELD:-}" ]]; then
  CHECK_SLOT_HELD=1 exec bash scripts/with-check-slot.sh bash scripts/check.sh "$@"   # relative to the repo root we cd-ed to above: "$0" may be relative to the old directory
fi
fail=0

echo "1. Shell scripts parse"
while IFS= read -r f; do
  bash -n "$f" || { echo "  syntax error: $f"; fail=1; }
  if command -v shellcheck >/dev/null 2>&1; then shellcheck -S warning "$f" || fail=1; fi
done < <(git ls-files '*.sh')

echo "2. Agent kit copies match (template is the source of truth)"
tpl=projects/_templates/starter/src/agents/create-agent.ts
pilot=projects/_sandbox/strands-pilot/create-agent.ts
# Line 2 is a per-copy comment; everything else must be identical.
if ! diff <(tail -n +3 "$tpl") <(tail -n +3 "$pilot") >/dev/null; then
  echo "  drift: $pilot differs from $tpl"; diff <(tail -n +3 "$tpl") <(tail -n +3 "$pilot") || true; fail=1
fi

echo "3. No secrets or env files tracked"
if git ls-files | grep -E '(^|/)\.env($|\.)' | grep -v '\.env\.example$'; then echo "  env file tracked"; fail=1; fi
if git grep -nIE '(AIza[0-9A-Za-z_-]{30,}|gsk_[0-9A-Za-z]{20,}|sk-[A-Za-z0-9]{20,}|lin_api_[0-9A-Za-z]{10,}|ghp_[0-9A-Za-z]{20,}|github_pat_[0-9A-Za-z_]{20,}|xox[bpa]-[0-9A-Za-z-]{10,}|BEGIN [A-Z ]*PRIVATE KEY)' -- . ':!scripts/check.sh'; then
  echo "  possible secret above"; fail=1
fi

echo "4. Special Ops skills check the kill switch first"
# skills/sentinel/team.md is the Sentinel Teams' brief: no metadata, always checked.
for f in skills/*/SKILL.md skills/sentinel/team.md; do
  [[ "$f" == */SKILL.md ]] && { grep -q '^  team: special-ops' "$f" || continue; }
  # The old exempt-from-stand-down marker is still accepted while the kill switch alias exists.
  grep -qE 'exempt-from-(kill-switch|stand-down)-check: "true"' "$f" && continue
  grep -q 'kill-switch.sh check' "$f" || { echo "  missing kill switch check: $f"; fail=1; }
done

echo "5. Special Ops skills follow the comms protocol"
bash scripts/lint-skills.sh || fail=1

echo "6. Script tests"
# Concurrent, at most CHECK_JOBS at a time; results print in file order (scripts/run-script-tests.sh).
run_all_tests=1
if [[ -n "$changed_base" ]]; then
  # Only the tests the change affects. Every doubt falls back to run_all_tests=1: a selector that is missing, crashes, prints
  # something else, a short list or a test that is not a tests/*.test.sh file.
  plan="$(bash scripts/affected-tests.sh "$changed_base" 2>/dev/null)" || plan=""
  plan_head="$(head -n 1 <<<"$plan")"
  if [[ "$plan_head" =~ ^mode=some\ count=([0-9]+)\ total=([0-9]+)$ ]]; then
    plan_count="${BASH_REMATCH[1]}"; plan_total="${BASH_REMATCH[2]}"
    plan_tests=(); plan_ok=1
    while IFS= read -r f; do
      [[ -n "$f" ]] || continue
      [[ "$f" =~ ^tests/[A-Za-z0-9._-]+\.test\.sh$ && -f "$f" ]] || plan_ok=0
      plan_tests+=("$f")
    done < <(tail -n +2 <<<"$plan")
    if (( plan_ok )) && (( ${#plan_tests[@]} == plan_count )); then
      run_all_tests=0
      echo "  --changed $changed_base: $plan_count of $plan_total tests are affected"
      if (( plan_count > 0 )); then bash scripts/run-script-tests.sh tests "${plan_tests[@]}" || fail=1; fi
    else
      echo "  --changed $changed_base: the selection could not be trusted; running every test"
    fi
  elif [[ "$plan_head" =~ ^mode=full\ reason=(.*)$ ]]; then
    echo "  --changed $changed_base: running every test (${BASH_REMATCH[1]})"
  else
    echo "  --changed $changed_base: no usable selection; running every test"
  fi
fi
if (( run_all_tests )); then bash scripts/run-script-tests.sh tests || fail=1; fi

echo "7. Lessons entries match the format, newest first"
bash scripts/lessons-format.sh || fail=1

echo "8. Pilot typechecks and unit tests (no network)"
if [[ -d projects/_sandbox/strands-pilot/node_modules ]]; then
  (cd projects/_sandbox/strands-pilot && npm run -s typecheck \
    && { out="$(npm test 2>&1)" || { echo "$out" | tail -25; false; }; } && echo "  unit tests pass") || fail=1
else
  echo "  skipped (run npm ci in projects/_sandbox/strands-pilot)"
fi

echo "9. Skill and agent frontmatter is strict YAML"
bash scripts/lint-frontmatter.sh || fail=1

echo "10. Nothing calls a deprecated alias (use /kill-switch and /status-report)"
bash scripts/alias-refs.sh || fail=1

echo "11. Factory config is valid and agent models match it"
bash scripts/factory-config.sh validate || fail=1
bash scripts/factory-config.sh drift || fail=1

echo "12. AGENTS.md code map is current and within budget (GH-180)"
bash scripts/codemap.sh check || fail=1

if [[ $fail -ne 0 ]]; then echo "FAILED"; exit 1; fi
echo "All checks passed"
