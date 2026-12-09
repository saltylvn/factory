#!/usr/bin/env bash
# OPS-171: every Needs Commander escalation template carries a "Suggested reason:" line (agent-comms.md).
# A template is a line containing "Needs Commander:" in skills/*/SKILL.md or skills/*/scripts/*; the line itself
# or one of the next 6 lines must contain "Suggested reason:". Fails listing each template without one.
# Usage: bash tests/escalation-reason.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
check() { # check <file>: count templates and failures
  local f="$1" n line
  while IFS=: read -r n line; do
    if ! sed -n "${n},$((n + 6))p" "$f" | grep -qE 'Suggested reason:|"\$sr"'; then
      echo "  FAIL: ${f#"$here"/}:$n has no Suggested reason line: ${line:0:90}"; fail=$((fail+1))
    else pass=$((pass+1)); fi
  done < <(grep -n 'Needs Commander:' "$f" || true)
  # "$sr" counts only where the script builds it with suggest(), which validates the slug through reason.sh.
  if grep -q '"\$sr"' "$f" && ! grep -q 'sr="\$(suggest ' "$f"; then
    echo "  FAIL: ${f#"$here"/} appends \"\$sr\" without building it with suggest()"; fail=$((fail+1)); fi
}
# Plain "escalate" instructions (no Needs Commander: template): the same line names the slug. "escalate (below)" is a
# pointer to a template that is checked itself.
check_plain() { # check_plain <file>
  local f="$1" n line
  while IFS=: read -r n line; do
    if [[ "$line" == *'Suggested reason:'* || "$line" == *'escalate (below)'* || "$line" == *agent-comms.md* ]]; then pass=$((pass+1))
    else echo "  FAIL: ${f#"$here"/}:$n escalates with no Suggested reason line: ${line:0:90}"; fail=$((fail+1)); fi
  done < <(grep -n -w 'escalate' "$f" || true)
}
# status-report only reads escalations (it quotes the format to parse it); it writes none.
for f in "$here"/skills/*/SKILL.md "$here"/skills/*/scripts/*; do
  [ -f "$f" ] || continue; [[ "$f" == */skills/status-report/* ]] && continue; check "$f"
done
for f in "$here"/skills/breach/SKILL.md "$here"/skills/recon/SKILL.md "$here"/skills/plan/SKILL.md; do check_plain "$f"; done
[ "$pass" -gt 0 ] || { echo "  FAIL: no Needs Commander templates found (scan broken?)"; fail=$((fail+1)); }
# The scan itself catches a template without the line.
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
printf '[X] Needs Commander: decide\nOptions:\n1. a\n' > "$tmp/bad.md"
before=$fail; check "$tmp/bad.md" >/dev/null; if [ "$fail" -eq $((before + 1)) ]; then fail=$before; else echo "  FAIL: scan missed a bad template"; fi
printf 'If it is missing, escalate and stop.\n' > "$tmp/plain.md"
before=$fail; check_plain "$tmp/plain.md" >/dev/null; if [ "$fail" -eq $((before + 1)) ]; then fail=$before; else echo "  FAIL: scan missed a plain escalate"; fi
printf 'x="$sr"\n' > "$tmp/sr.sh"
before=$fail; check "$tmp/sr.sh" >/dev/null; if [ "$fail" -eq $((before + 1)) ]; then fail=$before; else echo "  FAIL: scan accepted a bare \$sr"; fi
echo "escalation-reason: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
