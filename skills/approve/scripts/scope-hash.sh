#!/usr/bin/env bash
# Approved scope revision (OPS-140, design doc "Accountability" 3.4): a content hash of a ticket's
# Acceptance criteria section, so later changes and the acceptance record can be checked against it.
# Stdin: a ticket description, exactly as Linear's get_issue returns it. Out: 12 lowercase hex chars.
# Rules (playbook/patterns/accountability.md, "Scope revision"; changing them changes every hash):
#   Section: the lines after the first heading line `**Acceptance criteria**` / `**Acceptance criteria:**`
#     (any text after it on that line, case-insensitive) or `#..###### Acceptance criteria`, up to the next
#     `**<Name>:**` line, the next `#` heading, or the end. The heading line itself is not hashed.
#   Each line: CR removed; markdown backslash escapes undone (`\_` -> `_`); a link whose text and target
#     are the same once `http(s)://` is dropped becomes its text (`[route.sh](<http://route.sh>)` -> `route.sh`),
#     other links lose the `<>` around the target; leading/trailing whitespace removed, inner runs of spaces
#     and tabs become one space; a `-`, `*` or `+` bullet becomes `-`; a checkbox `[ ]`/`[x]`/`[X]` after
#     a bullet is dropped. Blank lines are dropped (Linear adds or removes them between list items).
#   Hash: the remaining lines joined with LF, ending in LF; sha256 (shasum -a 256, else sha256sum); first 12 hex.
# Exit 2 = empty input, 3 = no Acceptance criteria section (or one with no lines), 4 = no sha256 tool.
set -euo pipefail
die() { echo "scope-hash.sh: $1" >&2; exit "$2"; }

input="$(</dev/stdin)"
[ -n "${input//[[:space:]]/}" ] || die "empty input" 2

body="$(jq -Rs -c '
  def strip_scheme: sub("^https?://"; "");
  def norm:
    gsub("\r"; "")
    | gsub("\\\\(?<c>[!-/:-@\\[-`{-~])"; .c)
    | gsub("\\[(?<t>[^\\]\\n]*)\\]\\(<?(?<u>[^()<>\\s]*)>?\\)";
        if (.u | strip_scheme) == (.t | strip_scheme) then .t else "[\(.t)](\(.u))" end)
    | gsub("[ \t]+"; " ") | sub("^ "; "") | sub(" $"; "")
    | sub("^[-*+] "; "- ")
    | sub("^- \\[[ xX]\\]( |$)"; "- ");
  def heading: test("^\\s*(\\*\\*acceptance criteria:?\\*\\*|#{1,6}\\s+acceptance criteria\\b)"; "i");
  def next_section: test("^\\s*(\\*\\*[^*]+:\\*\\*|#{1,6}\\s)");
  split("\n") as $l
  | ([range(0; $l | length) | select($l[.] | heading)] | first) as $i
  | if $i == null then null
    else ([range($i + 1; $l | length) | select($l[.] | next_section)] | first // ($l | length)) as $j
    | [$l[$i + 1:$j][] | norm | select(. != "")]
    | if length == 0 then null else join("\n") + "\n" end
    end' <<<"$input")" || die "could not parse the description" 2
[ "$body" != null ] || die "no Acceptance criteria section" 3

if command -v shasum >/dev/null 2>&1; then sum="$(jq -j . <<<"$body" | shasum -a 256)"
elif command -v sha256sum >/dev/null 2>&1; then sum="$(jq -j . <<<"$body" | sha256sum)"
else die "needs shasum or sha256sum" 4; fi
echo "${sum:0:12}"
