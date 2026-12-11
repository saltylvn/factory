#!/usr/bin/env bash
# Factory settings: reads the settings file ops/factory-settings.md (markdown) and prints the mode and per-repo settings.
# Usage: settings.sh [file]   (no file -> stdin; dispatch passes the copy settings-main.sh read and verified on main)
# Prints:  MODE=guarded|express, then one "REPO <owner/repo> <guarded|express|prototype|off>" line per listed repo.
#          Unlisted repos print nothing and mean guarded.
# Anything missing or invalid (no json block, more than one, bad JSON, bad version/enum/repo name)
#   -> "MODE=guarded" + "REPOS=none", a one-line reason on stderr, exit 0 (fail closed, never stop dispatch).
# Locked rules (applied after validation, each noted on stderr):
#   - FACTORY_FIRST not 0 (default 1): product repos set to express or prototype are read as off. Product = not the
#     factory, not war-room, and not a registry row under projects/_sandbox/.
#   - The factory repo is never prototype: read as guarded.
# Env: FACTORY_ROOT (default ~/Builder), FACTORY_FIRST (default 1),
#      FACTORY_REPO (default saltylvn/the-factory), WAR_ROOM_REPO (default saltylvn/the-war-room).
# Format: playbook/patterns/modes.md. The doc text is data: it is parsed with awk/jq, never sourced or evaluated.
set -euo pipefail
root="${FACTORY_ROOT:-$HOME/Builder}"
factory_first="${FACTORY_FIRST:-1}"
factory_repo="${FACTORY_REPO:-saltylvn/the-factory}"
war_room_repo="${WAR_ROOM_REPO:-saltylvn/the-war-room}"

fallback() { echo "settings.sh: $1; using guarded" >&2; printf 'MODE=guarded\nREPOS=none\n'; exit 0; }

src="${1:--}"
if [ "$src" = - ]; then doc="$(cat)"
else [ -f "$src" ] && [ -r "$src" ] || fallback "settings doc not found: $src"; doc="$(cat -- "$src")"
fi

# Count opening ```json fences, then take the body of the only one (must be closed).
open_re='^[[:space:]]*```json[[:space:]]*$'
n="$(printf '%s\n' "$doc" | grep -cE "$open_re" || true)"
[ "$n" -ge 1 ] || fallback "no json block in the settings doc"
[ "$n" -eq 1 ] || fallback "more than one json block in the settings doc ($n)"
block="$(printf '%s\n' "$doc" | awk -v re="$open_re" '
  !inb && $0 ~ re { inb=1; next }
  inb && /^[[:space:]]*```[[:space:]]*$/ { closed=1; exit }
  inb { print }
  END { if (!closed) exit 3 }')" || fallback "json block is not closed"

# Validate and emit "<repo>\t<setting>" lines; jq exits non-zero on bad JSON or a failed check.
lines="$(printf '%s\n' "$block" | jq -er '
  def enum($xs): . as $v | $xs | index([$v]) != null;
  if type != "object" then error("not an object")
  elif .version != 1 then error("version must be 1")
  elif ((.mode | type) != "string" or ((.mode | enum(["guarded","express"])) | not)) then error("bad mode")
  elif (.repos | type) != "object" then error("repos must be an object")
  elif ((.updatedAt | type) != "string"
        or (.updatedAt | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}(:[0-9]{2}(\\.[0-9]+)?)?(Z|[+-][0-9]{2}:?[0-9]{2})$") | not))
    then error("updatedAt must be an ISO date-time")
  elif any(.repos | keys[]; test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$") | not) then error("repo names must be owner/repo")
  elif any(.repos[]; (type != "string") or (enum(["guarded","express","prototype","off"]) | not)) then error("bad repo setting")
  else "MODE\t\(.mode)", (.repos | to_entries | sort_by(.key)[] | "\(.key)\t\(.value)")
  end' 2>/dev/null)" || fallback "settings json is invalid (version, mode, repos, updatedAt or enum)"

lc() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
# Sandbox repos: registry rows whose local_path is under projects/_sandbox/.
sandbox=""
if [ -f "$root/ops/projects.tsv" ]; then
  sandbox="$(grep -v '^#' "$root/ops/projects.tsv" | awk -F'\t' '$3 ~ /^projects\/_sandbox\// { print tolower($2) }' || true)"
fi
is_sandbox() { [ -n "$sandbox" ] && printf '%s\n' "$sandbox" | grep -qxF -- "$1"; }

while IFS=$'\t' read -r repo setting; do
  if [ "$repo" = MODE ]; then echo "MODE=$setting"; continue; fi
  r="$(lc "$repo")"
  if [ "$r" = "$(lc "$factory_repo")" ]; then
    if [ "$setting" = prototype ]; then
      echo "settings.sh: $repo cannot be prototype (factory repo); reading guarded" >&2; setting=guarded
    fi
  elif [ "$r" != "$(lc "$war_room_repo")" ] && ! is_sandbox "$r" && [ "$factory_first" != 0 ]; then
    case "$setting" in express|prototype)
      echo "settings.sh: $repo is a product repo and FACTORY_FIRST=1; reading off instead of $setting" >&2; setting=off ;;
    esac
  fi
  echo "REPO $repo $setting"
done <<<"$lines"
