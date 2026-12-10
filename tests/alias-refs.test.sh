#!/usr/bin/env bash
# Tests for scripts/alias-refs.sh: no skill or agent file calls a deprecated alias
# (/sitrep, /stand-down, scripts under skills/sitrep/ or skills/stand-down/) outside the alias folders. Usage: bash tests/alias-refs.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
lint="$here/scripts/alias-refs.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
code_of() { set +e; bash "$lint" "$@" >"$tmp/out" 2>&1; local c=$?; set -e; echo "$c"; }
# repo <name>: a fixture git repo with the two alias folders, which may name themselves.
repo() {
  local r="$tmp/$1"; mkdir -p "$r/agents" "$r/skills/sitrep" "$r/skills/stand-down/scripts" "$r/skills/ok"
  printf '# /sitrep (deprecated alias)\n' > "$r/skills/sitrep/SKILL.md"
  printf 'echo "stand-down.sh is deprecated" >&2\n' > "$r/skills/stand-down/scripts/stand-down.sh"
  printf 'Run `bash ~/Builder/skills/kill-switch/scripts/kill-switch.sh check`. See skills/sitrep for the alias.\n' > "$r/skills/ok/SKILL.md"
  printf 'Use for /status-report.\n' > "$r/agents/a.md"
  git -C "$r" init -q; git -C "$r" add -A
}
track() { git -C "$tmp/$1" add -A; }

repo clean; t [ "$(code_of "$tmp/clean")" -eq 0 ]

# The real repo passes.
t [ "$(code_of "$here")" -eq 0 ]

repo agentsitrep; printf 'Use for /status-report (/sitrep is its alias).\n' > "$tmp/agentsitrep/agents/a.md"; track agentsitrep
t [ "$(code_of "$tmp/agentsitrep")" -eq 1 ]; t grep -q 'agents/a.md:1' "$tmp/out"

repo teamstanddown; printf 'Run `bash ~/Builder/skills/stand-down/scripts/stand-down.sh check`.\n' > "$tmp/teamstanddown/skills/ok/team.md"; track teamstanddown
t [ "$(code_of "$tmp/teamstanddown")" -eq 1 ]; t grep -q 'skills/ok/team.md:1' "$tmp/out"

repo readme; printf -- '- `/sitrep`: old name.\n' > "$tmp/readme/skills/README.md"; track readme
t [ "$(code_of "$tmp/readme")" -eq 1 ]

# The /stand-down slash command, and direct calls into the alias folders' scripts.
repo slashsd; printf 'Pause with `/stand-down`.\n' > "$tmp/slashsd/agents/a.md"; track slashsd
t [ "$(code_of "$tmp/slashsd")" -eq 1 ]; t grep -q 'agents/a.md:1' "$tmp/out"
repo sitrepsh; printf 'Run `bash ~/Builder/skills/sitrep/scripts/sitrep-github.sh`.\n' > "$tmp/sitrepsh/skills/ok/SKILL.md"; track sitrepsh
t [ "$(code_of "$tmp/sitrepsh")" -eq 1 ]; t grep -q 'skills/ok/SKILL.md:1' "$tmp/out"
repo sitrepnc; printf 'bash skills/sitrep/scripts/needs-commander.sh\n' > "$tmp/sitrepnc/agents/a.md"; track sitrepnc
t [ "$(code_of "$tmp/sitrepnc")" -eq 1 ]
repo sdother; printf 'bash ~/Builder/skills/stand-down/scripts/other.sh\n' > "$tmp/sdother/agents/a.md"; track sdother
t [ "$(code_of "$tmp/sdother")" -eq 1 ]
# Not aliases: the legacy flag file, folder mentions, and the new names.
repo notalias; printf 'The legacy ~/Builder/.stand-down flag; see skills/stand-down. Run /kill-switch.\n' > "$tmp/notalias/agents/a.md"; track notalias
t [ "$(code_of "$tmp/notalias")" -eq 0 ]
# The alias folders may call their own scripts.
repo selfcall; printf 'bash ~/Builder/skills/sitrep/scripts/sitrep-github.sh\n' >> "$tmp/selfcall/skills/sitrep/SKILL.md"; track selfcall
t [ "$(code_of "$tmp/selfcall")" -eq 0 ]

# OPS-169: scripts/ is scanned too (alias-refs.sh itself is excluded: it names the aliases).
repo scriptsd; mkdir -p "$tmp/scriptsd/scripts"; printf 'bash skills/stand-down/scripts/stand-down.sh check\n' > "$tmp/scriptsd/scripts/x.sh"; track scriptsd
t [ "$(code_of "$tmp/scriptsd")" -eq 1 ]; t grep -q 'scripts/x.sh:1' "$tmp/out"
repo scriptslash; mkdir -p "$tmp/scriptslash/scripts"; printf 'echo "run /sitrep"\n' > "$tmp/scriptslash/scripts/x.sh"; track scriptslash
t [ "$(code_of "$tmp/scriptslash")" -eq 1 ]
repo selfexcl; mkdir -p "$tmp/selfexcl/scripts"; printf '# deprecated: /sitrep and stand-down.sh\n' > "$tmp/selfexcl/scripts/alias-refs.sh"; track selfexcl
t [ "$(code_of "$tmp/selfexcl")" -eq 0 ]
repo scriptsok; mkdir -p "$tmp/scriptsok/scripts"; printf '# legacy ~/Builder/.stand-down flag; see skills/sitrep.\n' > "$tmp/scriptsok/scripts/x.sh"; track scriptsok
t [ "$(code_of "$tmp/scriptsok")" -eq 0 ]
# Paths padded with ./ or // segments still count.
repo dotseg; printf 'bash ~/Builder/skills/sitrep/./scripts/x.sh\n' > "$tmp/dotseg/agents/a.md"; track dotseg
t [ "$(code_of "$tmp/dotseg")" -eq 1 ]; t grep -q 'agents/a.md:1' "$tmp/out"
repo dblslash; printf 'bash ~/Builder/skills//stand-down//scripts/other.sh\n' > "$tmp/dblslash/agents/a.md"; track dblslash
t [ "$(code_of "$tmp/dblslash")" -eq 1 ]
repo dotlead; printf 'bash skills/./sitrep/scripts/x.sh\n' > "$tmp/dotlead/skills/ok/SKILL.md"; track dotlead
t [ "$(code_of "$tmp/dotlead")" -eq 1 ]
# A bare call to an alias script name, with no folder.
repo bare; printf 'Run `bash sitrep-github.sh` from the scripts folder.\n' > "$tmp/bare/agents/a.md"; track bare
t [ "$(code_of "$tmp/bare")" -eq 1 ]; t grep -q 'agents/a.md:1' "$tmp/out"
repo barescript; mkdir -p "$tmp/barescript/scripts"; printf '"$here"/sitrep-github.sh\n' > "$tmp/barescript/scripts/x.sh"; track barescript
t [ "$(code_of "$tmp/barescript")" -eq 1 ]
# The new name is not an alias.
repo newname; printf 'bash status-report-github.sh\n' > "$tmp/newname/agents/a.md"; track newname
t [ "$(code_of "$tmp/newname")" -eq 0 ]

# Untracked files are ignored (the check covers tracked files only).
repo untracked; printf '/sitrep\n' > "$tmp/untracked/agents/scratch.md"
t [ "$(code_of "$tmp/untracked")" -eq 0 ]

# Bad input: not a git repo.
mkdir -p "$tmp/plain"; t [ "$(code_of "$tmp/plain")" -eq 2 ]

echo "alias-refs: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
