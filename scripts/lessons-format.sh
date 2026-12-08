#!/usr/bin/env bash
# Lessons format check (OPS-55): every entry in playbook/lessons.md is one line
#   - YYYY-MM-DD — <project> — <lesson> — <what I'll do differently>
# with " — " (space, em dash, space) between exactly four non-empty fields, newest first.
# Any line starting with a list bullet (-, *, +) is an entry; other lines (title, intro) are free text.
# Usage: bash scripts/lessons-format.sh [file]   (default: playbook/lessons.md)
# Exit 0 = ok, 1 = bad entries (one message per line), 2 = file not readable.
set -euo pipefail
cd "$(dirname "$0")/.."
file="${1:-playbook/lessons.md}"
[[ -r "$file" ]] || { echo "lessons file not readable: $file" >&2; exit 2; }

sep=' — '
bad=0; n=0; prev=""
err() { echo "  $file line $n: $1"; bad=1; }
while IFS= read -r line || [[ -n "$line" ]]; do
  n=$((n+1))
  [[ "$line" =~ ^[[:space:]]*[-*+][[:space:]] ]] || continue
  [[ "$line" == "- "* ]] || { err "entries start with \"- \""; continue; }
  rest="${line#- }"; fields=()
  while [[ "$rest" == *"$sep"* ]]; do fields+=("${rest%%"$sep"*}"); rest="${rest#*"$sep"}"; done
  fields+=("$rest")
  if [[ ${#fields[@]} -ne 4 ]]; then
    err "expected 4 fields separated by \"$sep\" (date — project — lesson — what I'll do differently), got ${#fields[@]}"; continue
  fi
  empty=0; for f in "${fields[@]}"; do [[ "$f" =~ [^[:space:]] ]] || empty=1; done
  [[ $empty -eq 0 ]] || { err "empty field"; continue; }
  d="${fields[0]}"
  if ! [[ "$d" =~ ^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$ ]]; then
    err "date must be YYYY-MM-DD, got \"$d\""; continue
  fi
  if [[ -n "$prev" && "$d" > "$prev" ]]; then err "$d is newer than the entry above ($prev): newest first"; fi
  prev="$d"
done < "$file"
exit "$bad"
