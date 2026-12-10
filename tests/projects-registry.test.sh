#!/usr/bin/env bash
# Lints ops/projects.tsv, the registry Breacher and Overwatch read. Usage: bash tests/projects-registry.test.sh [registry]
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
registry="${1:-$here/ops/projects.tsv}"
[[ -r "$registry" ]] || { echo "registry not found: $registry" >&2; exit 2; }
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }

rows="$(grep -v '^#' "$registry" | grep -v '^[[:space:]]*$' || true)"
[[ -n "$rows" ]] || { echo "projects-registry: no projects in $registry"; exit 1; }
n=0
while IFS= read -r row; do
  n=$((n+1))
  t [ "$(awk -F'\t' '{print NF}' <<<"$row")" -eq 6 ]                 # exactly 6 tab-separated columns
  IFS=$'\t' read -r name github local_path check pr_mode ui_check <<<"$row"
  t [ -n "$name" ]
  t [ -n "$check" ]                                                     # "-" when discovered from the repo
  t [ -n "$ui_check" ]                                                  # "-" when the project has no UI check
  t grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' <<<"$github"        # owner/repo
  t grep -Eq '^(ready|draft)$' <<<"$pr_mode"
  [[ "$local_path" != /* && "$local_path" != *..* ]] && t true || t false   # relative to ~/Builder, no escapes
done <<<"$rows"
# Breacher looks projects up case-insensitively, so names must be unique ignoring case.
t [ "$(cut -f1 <<<"$rows" | tr '[:upper:]' '[:lower:]' | sort | uniq -d | wc -l | tr -d ' ')" -eq 0 ]
t [ "$(cut -f2 <<<"$rows" | sort | uniq -d | wc -l | tr -d ' ')" -eq 0 ]

# Pinned check commands (OPS-67): each set once the project's CI runs it on the default branch.
# Only the real registry is pinned; a registry passed as an argument is linted for shape only.
if [[ "$registry" == "$here/ops/projects.tsv" ]]; then
  check_of() { awk -F'\t' -v p="$1" '!/^#/ && tolower($1)==tolower(p) {print $4; exit}' <<<"$rows"; }
  t [ "$(check_of "War Room")" = "npm run check" ]                     # saltylvn/the-war-room#17
  t [ "$(check_of atlas)" = "npm run check" ]                          # saltylvn/atlas-optim#327
  t [ "$(check_of handoff)" = "make check" ]                           # saltylvn/handoff#20
  # benchmark stays "-" until saltylvn/benchmark#52 merges (follow-up); then it must be "npm run check".
  t grep -Eq '^(-|npm run check)$' <<<"$(check_of benchmark)"
fi

echo "projects-registry: $pass passed, $fail failed ($n projects)"; [ "$fail" -eq 0 ]
