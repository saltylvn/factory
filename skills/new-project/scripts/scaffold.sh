#!/usr/bin/env bash
# Usage: bash scaffold.sh <slug>   — copies the starter template into ~/Builder/projects/<slug>
set -euo pipefail
slug="${1:?usage: scaffold.sh <slug>}"
[[ "$slug" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { echo "slug must be lowercase letters, digits, hyphens" >&2; exit 1; }
root="$HOME/Builder/projects"; dest="$root/$slug"
[[ -e "$dest" ]] && { echo "exists: $dest" >&2; exit 1; }
cp -R "$root/_templates/starter" "$dest"
cd "$dest"
git init -q -b main
git add -A
git commit -q -m "Scaffold $slug from Builder starter template"
echo "created $dest"
