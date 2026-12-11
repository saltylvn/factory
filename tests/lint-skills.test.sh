#!/usr/bin/env bash
# Tests for scripts/lint-skills.sh. Spec rules use tests/fixtures/lint-skills/: pass/ is a valid
# repo; each fail/<rule>.md is dropped into a copy of it as skills/<rule>/SKILL.md (fail/agents/<x>.md
# as agents/<x>.md) and must fail. Size limits are generated here. Usage: bash tests/lint-skills.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
lint="$here/scripts/lint-skills.sh"
fx="$here/tests/fixtures/lint-skills"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
# code_of <skills-dir>: exit code of the linter; its output goes to $tmp/out.
code_of() { set +e; bash "$lint" "$1" >"$tmp/out" 2>&1; local c=$?; set -e; echo "$c"; }
said() { grep -qF -- "$1" "$tmp/out" || { echo "  output lacked: $1"; cat "$tmp/out"; false; }; }
# case_from <case>: a fresh copy of the passing fixture repo.
case_from() { cp -R "$fx/pass" "$tmp/$1"; }
drop_skill() { mkdir -p "$tmp/$1/skills/$2"; cp "$3" "$tmp/$1/skills/$2/SKILL.md"; }
# expect_fail <case> <message>: the case fails (exit 1) and names the problem.
expect_fail() { t [ "$(code_of "$tmp/$1/skills")" -eq 1 ]; t said "$2"; }

# --- Agent Skills spec (agentskills.io/specification) -------------------------------------
case_from ok
t [ "$(code_of "$tmp/ok/skills")" -eq 0 ]
t [ ! -s "$tmp/out" ]                                          # clean run prints nothing

for f in "$fx"/fail/*.md; do
  rule="$(basename "$f" .md)"; case_from "$rule"; drop_skill "$rule" "$rule" "$f"
done
expect_fail no-frontmatter 'no frontmatter: skills/no-frontmatter/SKILL.md'
expect_fail bad-yaml 'invalid YAML frontmatter: skills/bad-yaml/SKILL.md'
expect_fail no-name 'skills/no-name/SKILL.md: missing name'
expect_fail no-description 'skills/no-description/SKILL.md: missing description'
expect_fail empty-description 'skills/empty-description/SKILL.md: description is empty'
expect_fail name-mismatch "name 'some-other-name' does not match its folder 'name-mismatch'"
expect_fail name-chars "name 'Name--Chars' must be lowercase letters, digits and single hyphens"
expect_fail metadata-non-string "metadata.version must be a string"
expect_fail unknown-key "unknown frontmatter key 'tags'"
expect_fail missing-script 'skills/missing-script/SKILL.md: references missing file scripts/nope.sh'
expect_fail missing-link 'references missing file references/NOPE.md'
expect_fail missing-repo-ref 'references missing file ~/Builder/playbook/patterns/nope.md'
expect_fail name-leading-hyphen "name '-name-leading-hyphen' must be lowercase letters, digits and single hyphens"
expect_fail name-trailing-hyphen "name 'name-trailing-hyphen-' must be lowercase letters, digits and single hyphens"
# Valid YAML with no JSON form (.nan) must fail, not skip the file (Sentinel Round 1).
expect_fail non-json-value 'skills/non-json-value/SKILL.md: frontmatter could not be checked'

# Skill-folder references: ./… and ${CLAUDE_SKILL_DIR}/… resolve from the skill folder.
case_from skilldir
# shellcheck disable=SC2016  # ${CLAUDE_SKILL_DIR} is literal skill text
printf -- '---\nname: skilldir\ndescription: d\n---\nRun ${CLAUDE_SKILL_DIR}/scripts/ok.sh and ./scripts/ok.sh.\n' > "$tmp/x.md"
drop_skill skilldir skilldir "$tmp/x.md"; mkdir -p "$tmp/skilldir/skills/skilldir/scripts"; : > "$tmp/skilldir/skills/skilldir/scripts/ok.sh"
t [ "$(code_of "$tmp/skilldir/skills")" -eq 0 ]
rm "$tmp/skilldir/skills/skilldir/scripts/ok.sh"
expect_fail skilldir 'references missing file ${CLAUDE_SKILL_DIR}/scripts/ok.sh'
t said 'references missing file ./scripts/ok.sh'

# References that resolve outside the repo root fail even when the target exists: .. and symlinks.
printf 'outside\n' > "$tmp/outside.md"
case_from dotdot
printf -- '---\nname: dotdot\ndescription: d\n---\nSee [x](../../../outside.md).\n' > "$tmp/x.md"; drop_skill dotdot dotdot "$tmp/x.md"
expect_fail dotdot 'reference leaves the repo: ../../../outside.md'
case_from symlink
printf -- '---\nname: symlink\ndescription: d\n---\nSee [x](references/link.md).\n' > "$tmp/x.md"; drop_skill symlink symlink "$tmp/x.md"
mkdir -p "$tmp/symlink/skills/symlink/references"; ln -s "$tmp/outside.md" "$tmp/symlink/skills/symlink/references/link.md"
expect_fail symlink 'reference leaves the repo: references/link.md'

# An unreadable SKILL.md is reported as unreadable (skipped as root, who can read anything).
if [ "$(id -u)" -ne 0 ]; then
  case_from unreadable; drop_skill unreadable unreadable "$fx/pass/skills/minimal/SKILL.md"
  sed -i.bak 's/^name: minimal/name: unreadable/' "$tmp/unreadable/skills/unreadable/SKILL.md"
  chmod 000 "$tmp/unreadable/skills/unreadable/SKILL.md"
  expect_fail unreadable 'unreadable file: skills/unreadable/SKILL.md'
  chmod 644 "$tmp/unreadable/skills/unreadable/SKILL.md"
fi

# metadata must be a map at all.
case_from meta-scalar
printf -- '---\nname: meta-scalar\ndescription: d\nmetadata: just-a-string\n---\n' > "$tmp/x.md"
drop_skill meta-scalar meta-scalar "$tmp/x.md"
expect_fail meta-scalar 'metadata must be a map'

# Length limits: name 64, description 1024, compatibility 500 (characters).
long() { printf "%${1}s" '' | tr ' ' "$2"; }
n64="$(long 64 a)"; n65="$(long 65 a)"
case_from name64; printf -- '---\nname: %s\ndescription: d\n---\n' "$n64" > "$tmp/x.md"; drop_skill name64 "$n64" "$tmp/x.md"
t [ "$(code_of "$tmp/name64/skills")" -eq 0 ]
case_from name65; printf -- '---\nname: %s\ndescription: d\n---\n' "$n65" > "$tmp/x.md"; drop_skill name65 "$n65" "$tmp/x.md"
expect_fail name65 'name is 65 characters (spec: 1-64)'
case_from desc1024; printf -- '---\nname: desc1024\ndescription: %s\n---\n' "$(long 1024 d)" > "$tmp/x.md"; drop_skill desc1024 desc1024 "$tmp/x.md"
t [ "$(code_of "$tmp/desc1024/skills")" -eq 0 ]
case_from desc1025; printf -- '---\nname: desc1025\ndescription: %s\n---\n' "$(long 1025 d)" > "$tmp/x.md"; drop_skill desc1025 desc1025 "$tmp/x.md"
expect_fail desc1025 'description is 1025 characters (spec: max 1024)'
case_from compat; printf -- '---\nname: compat\ndescription: d\ncompatibility: %s\n---\n' "$(long 501 c)" > "$tmp/x.md"; drop_skill compat compat "$tmp/x.md"
expect_fail compat 'compatibility is 501 characters (spec: 1-500)'

# Body size: under 500 lines (spec), warning (exit 0) from 400 (80%).
body() { printf -- '---\nname: %s\ndescription: d\n---\n' "$1"; for ((i = 0; i < $2; i++)); do echo "line $i"; done; }
case_from b399; body b399 399 > "$tmp/x.md"; drop_skill b399 b399 "$tmp/x.md"
t [ "$(code_of "$tmp/b399/skills")" -eq 0 ]; t [ ! -s "$tmp/out" ]
case_from b400; body b400 400 > "$tmp/x.md"; drop_skill b400 b400 "$tmp/x.md"
t [ "$(code_of "$tmp/b400/skills")" -eq 0 ]; t said 'warning: skills/b400/SKILL.md: body is 400 lines'
case_from b500; body b500 500 > "$tmp/x.md"; drop_skill b500 b500 "$tmp/x.md"
expect_fail b500 'skills/b500/SKILL.md: body is 500 lines (spec: keep under 500'

# Every documented Claude Code extension key is allowed.
case_from ext
printf -- '---\nname: ext\ndescription: d\nwhen_to_use: w\nargument-hint: "[x]"\narguments: [a, b]\ndisable-model-invocation: true\nuser-invocable: false\nallowed-tools: Read\ndisallowed-tools: Write\nmodel: inherit\neffort: low\ncontext: fork\nagent: overwatch\nbackground: false\nhooks: {}\npaths: "*.md"\nshell: bash\n---\n' > "$tmp/x.md"
drop_skill ext ext "$tmp/x.md"
t [ "$(code_of "$tmp/ext/skills")" -eq 0 ]

# Agents: strict YAML with name and description.
for f in "$fx"/fail/agents/*.md; do
  a="agent-$(basename "$f" .md)"; case_from "$a"; cp "$f" "$tmp/$a/agents/"
done
expect_fail agent-no-description 'agents/no-description.md: missing description'
expect_fail agent-bad-yaml 'invalid YAML frontmatter: agents/bad-yaml.md'
expect_fail agent-non-json-value 'agents/non-json-value.md: frontmatter could not be checked'

# --- Factory conventions (Special Ops skills) -------------------------------------------
# skill <case> <name> <body>: a special-ops skill in a fresh copy of the passing repo.
skill() {
  [[ -d "$tmp/$1" ]] || { case_from "$1"; printf 'x\n' > "$tmp/$1/playbook/patterns/agent-comms.md"; printf 'x\n' > "$tmp/$1/playbook/patterns/review-categories.md"; }
  mkdir -p "$tmp/$1/skills/$2"; printf -- '---\nname: %s\ndescription: d\n%s\n' "$2" "$3" > "$tmp/$1/skills/$2/SKILL.md"
}
# The queue is declared with `queue: read|write|none`; the old `linear:` spelling is accepted until the Linear removal PR.
ok_write=$'metadata:\n  team: special-ops\n  queue: write\n---\nRun kill-switch.sh check. Follow ~/Builder/playbook/patterns/agent-comms.md.'
ok_read=$'metadata:\n  team: special-ops\n  queue: read\n---\nRun kill-switch.sh check.'
ok_none=$'metadata:\n  team: special-ops\n  queue: none\n---\nRun kill-switch.sh check.'
old_write=${ok_write/queue: write/linear: write}
old_read=${ok_read/queue: read/linear: read}
other=$'---\nNot special ops; no rules apply.'

skill good a "$ok_write"; skill good b "$ok_read"; skill good c "$other"; skill good d "$ok_none"
t [ "$(code_of "$tmp/good/skills")" -eq 0 ]
skill oldgood a "$old_write"; skill oldgood b "$old_read"      # the old spelling still passes
t [ "$(code_of "$tmp/oldgood/skills")" -eq 0 ]

skill nocomms a "${ok_write/Follow ~\/Builder\/playbook\/patterns\/agent-comms.md./}"
t [ "$(code_of "$tmp/nocomms/skills")" -eq 1 ]               # writes to the queue without the protocol
t said 'writes to the queue without agent-comms.md'
skill oldnocomms a "${old_write/Follow ~\/Builder\/playbook\/patterns\/agent-comms.md./}"
t [ "$(code_of "$tmp/oldnocomms/skills")" -eq 1 ]            # ... under either spelling

skill noqueue a $'metadata:\n  team: special-ops\n---\nRun kill-switch.sh check.'
t [ "$(code_of "$tmp/noqueue/skills")" -eq 1 ]               # must declare queue: read|write|none
t said "missing 'queue: read|write|none'"

skill badvalue a $'metadata:\n  team: special-ops\n  queue: sometimes\n---\nRun kill-switch.sh check.'
t [ "$(code_of "$tmp/badvalue/skills")" -eq 1 ]; t said "bad 'queue: read|write|none' in metadata ('sometimes')"
skill oldbadvalue a $'metadata:\n  team: special-ops\n  linear: sometimes\n---\nRun kill-switch.sh check.'
t [ "$(code_of "$tmp/oldbadvalue/skills")" -eq 1 ]

# Both spellings at once: every declaration is checked, so a write cannot hide behind a harmless old line.
skill bothhide a $'metadata:\n  team: special-ops\n  linear: none\n  queue: write\n---\nRun kill-switch.sh check.'
t [ "$(code_of "$tmp/bothhide/skills")" -eq 1 ]
skill bothok a "${ok_write/  queue: write/  linear: read
  queue: write}"
t [ "$(code_of "$tmp/bothok/skills")" -eq 0 ]

skill sentinelok sentinel "$ok_write"$'\nTag every finding from ~/Builder/playbook/patterns/review-categories.md.'
t [ "$(code_of "$tmp/sentinelok/skills")" -eq 0 ]
skill nocats sentinel "$ok_write"
t [ "$(code_of "$tmp/nocats/skills")" -eq 1 ]                # Sentinel must tag findings from review-categories.md

skill oldkey a "${ok_write/  queue: write/  queue: write
  call-sign: a}"
t [ "$(code_of "$tmp/oldkey/skills")" -eq 1 ]                # metadata key is agent-name:, not call-sign:
skill newkey a "${ok_write/  queue: write/  queue: write
  agent-name: a}"
t [ "$(code_of "$tmp/newkey/skills")" -eq 0 ]

t [ "$(code_of "$tmp/missing")" -eq 2 ]                      # no such directory
# The real skills and agents pass.
t [ "$(code_of "$here/skills")" -eq 0 ]

echo "lint-skills: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
