#!/usr/bin/env bash
# Prints one TSV row per project folder: folder, last_commit, branch, origin, has_claude_md
set -euo pipefail
cd "$HOME/Builder/projects"
printf 'folder\tlast_commit\tbranch\torigin\thas_claude_md\n'
for d in */; do
  d="${d%/}"; [[ "$d" == _* ]] && continue
  if [[ "$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" == "$PWD/$d" ]]; then
    last=$(git -C "$d" log -1 --format=%cs 2>/dev/null || echo none)
    br=$(git -C "$d" branch --show-current 2>/dev/null || echo -)
    origin=$(git -C "$d" remote get-url origin 2>/dev/null | sed -E 's#(git@github.com:|https://github.com/)##; s#\.git$##' || true)
  else last="not a repo"; br="-"; origin=""; fi
  [[ -f "$d/CLAUDE.md" ]] && cm=yes || cm=no
  printf '%s\t%s\t%s\t%s\t%s\n' "$d" "$last" "$br" "${origin:--}" "$cm"
done
