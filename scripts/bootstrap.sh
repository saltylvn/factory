#!/usr/bin/env bash
# Set up the Factory on a machine (new Mac or after a fresh clone). Safe to re-run.
# Usage: bash scripts/bootstrap.sh
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
skills_dir="$HOME/.claude/skills"

ok()   { printf '  ok    %s\n' "$1"; }
warn() { printf '  warn  %s\n' "$1"; }

echo "Factory root: $root"
[[ "$root" == "$HOME/Builder" ]] || warn "expected ~/Builder; skill scripts assume that path"

echo "Tools"
for t in git gh node npm; do
  if command -v "$t" >/dev/null 2>&1; then ok "$t"; else warn "$t missing"; fi
done
if gh auth status >/dev/null 2>&1; then ok "gh signed in"; else warn "run: gh auth login"; fi

echo "Folders"
for d in projects/_archive projects/_backups projects/_sandbox; do
  mkdir -p "$root/$d"; ok "$d"
done

echo "Skills -> $skills_dir"
mkdir -p "$skills_dir"
for s in "$root"/skills/*/; do
  name="$(basename "$s")"; link="$skills_dir/$name"; target="${s%/}"
  if [[ -L "$link" && "$(readlink "$link")" == "$target" ]]; then ok "$name"
  elif [[ -e "$link" ]]; then warn "$name: $link exists and is not our symlink; left alone"
  else ln -s "$target" "$link"; ok "$name (linked)"
  fi
done

echo "Agents -> $HOME/.claude/agents"
mkdir -p "$HOME/.claude/agents"
for a in "$root"/agents/*.md; do
  name="$(basename "$a")"; [[ "$name" == "README.md" ]] && continue
  link="$HOME/.claude/agents/$name"
  if [[ -L "$link" && "$(readlink "$link")" == "$a" ]]; then ok "$name"
  elif [[ -e "$link" ]]; then warn "$name: $link exists and is not our symlink; left alone"
  else ln -s "$a" "$link"; ok "$name (linked)"
  fi
done

echo "Compatibility"
if [[ -e "$HOME/engineering-projects" ]]; then ok "$HOME/engineering-projects present"
else ln -s "$root/projects" "$HOME/engineering-projects"; ok "$HOME/engineering-projects (linked)"
fi

echo "Next: clone your project repos into projects/ (see projects/INDEX.md), then run bash scripts/check.sh"
