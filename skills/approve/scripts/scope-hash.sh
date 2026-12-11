#!/usr/bin/env bash
# Approved scope revision (OPS-140, design doc "Accountability" 3.4): a content hash of a ticket's description,
# recorded at approval (`scope=<hash>`) so later edits and the acceptance record can be checked against it.
# Usage: scope-hash.sh          stdin = the description text, exactly as the queue holds it
#        scope-hash.sh --json   stdin = a JSON object with `description` (string or null), e.g. the ticket object that
#                               `queue-github.sh show GH-<n>` prints: pipe it in as it is, never retype the text
# Since phase 6 the description comes from the GitHub issue body; WHAT is hashed and how it is normalised did not change
# (every hash recorded earlier stays valid), and only `description` counts: title, state, labels and blockers do not.
# Out:   32 lowercase hex chars (the first 128 bits of sha256; shasum -a 256, else sha256sum).
# What is hashed: the WHOLE description except the Readiness block (OPS-147 writes it; it holds the hash itself):
#   a column-0 line starting `**Readiness:**`, then directly under it only blank lines and OPS-147's reason
#   bullets (`- Clarity|Complexity|Verifiability <1-3>: ...` and `- To raise: ...`, `-` or `*`). The first other
#   line ends the block and is hashed, so criteria can never hide in it. It must have
#   exactly one Acceptance criteria heading (`**Acceptance criteria**...`, `**Acceptance criteria:**...` or
#   `#..###### Acceptance criteria`, case-insensitive, outside code fences) and at most one Readiness block.
# Normalisation (kept from the previous tracker, harmless on GitHub; changing it changes every hash: a Commander decision):
#   - `\r\n` and a lone `\r` are line ends (never deleted inside a line).
#   - Inside ``` / ~~~ fences (delimiter lines included) and inside backtick code spans nothing else changes.
#   - Elsewhere: markdown backslash escapes are undone (`\_` -> `_`); the old tracker's autolinks become their text, only
#     when the target is the text itself or `http://` + the text (`[route.sh](<http://route.sh>)` -> `route.sh`;
#     an https -> http change stays a link and changes the hash); other links lose the `<>` around the target;
#     runs of spaces/tabs become one space and line ends are trimmed; a `-`, `*` or `+` bullet becomes `-`;
#     a checkbox `[ ]`/`[x]`/`[X]` after a bullet is dropped (ticking a box is not a change); blank lines are
#     dropped (the old tracker added or removed them between list items).
#   - Lines are joined with LF, ending in LF.
# Exit: 2 empty description (callers record scope=none); 3 no Acceptance criteria heading (scope=none);
#   4 no sha256 tool; 5 more than one Acceptance criteria heading or Readiness block (callers hold/stop, never none);
#   6 jq missing or the input unreadable (callers stop).
# For checkers (OPS-144 dispatch hold, OPS-147 readiness): use --json only (plain-text mode reads stdin through
#   the shell, which drops trailing newlines, so it can differ at an unclosed fence); compare against the recorded hash; a current `none`
#   or ANY non-zero exit when a hash was recorded is a MISMATCH (hold), never a pass.
set -euo pipefail
die() { echo "scope-hash.sh: $1" >&2; exit "$2"; }
mode=text
case "${1:-}" in --json) mode=json ;; "") ;; *) die "usage: scope-hash.sh [--json] < description" 6 ;; esac
command -v jq >/dev/null 2>&1 || die "needs jq" 6

prog='
def norm:
  gsub("(?<code>(?<!`)(?<tick>`+)(?!`).*?(?<!`)\\k<tick>(?!`))|(?<esc>\\\\[!-/:-@\\[-`{-~])|(?<link>\\[(?<t>[^\\]]*)\\]\\(<?(?<u>[^()<>\\s]*)>?\\))|(?<ws>[ \t]+)";
    if .code then .code
    elif .esc then .esc[1:]
    elif .link then (if .u == .t or .u == "http://" + .t then .t else "[\(.t)](\(.u))" end)
    else " " end)
  | sub("^ "; "") | sub(" $"; "")
  | sub("^[-*+] "; "- ") | sub("^- \\[[ xX]\\]( |$)"; "- ");
def ac_heading: test("^ {0,3}(\\*\\*acceptance criteria(\\*\\*|:\\*\\*)|#{1,6}[ \t]+acceptance criteria([ \t:]|$))"; "i");
def readiness: test("^\\*\\*Readiness:\\*\\*");
def under_readiness: test("^[ \t]*$|^[ \t]*[*-][ \t]*((Clarity|Complexity|Verifiability) [1-3]|To raise):");
def scope:
  if gsub("\\s"; "") == "" then {status: "empty"}
  else
    # 1. Line ends, then mark fenced lines (fence delimiters included).
    (gsub("\r\n?"; "\n") | split("\n")
     | reduce .[] as $l ({fence: null, out: []};
         if .fence then
           .fence as $fc | .out += [{f: true, s: $l}]
           | if ($l | test("^[ \t]*" + $fc[0:1] + "{\($fc | length),}[ \t]*$")) then .fence = null else . end
         else
           ($l | capture("^[ \t]*(?<f>`{3,}|~{3,})") // null) as $o
           | if $o then .fence = $o.f | .out += [{f: true, s: $l}] else .out += [{f: false, s: $l}] end
         end)
     | .out) as $lines
    # 2. Drop the Readiness block: its line and the blank lines and reason bullets directly under it.
    | (reduce $lines[] as $x ({skip: false, n: 0, out: []};
         if ($x.f | not) and ($x.s | readiness) then .skip = true | .n += 1
         elif .skip and ($x.f | not) and ($x.s | under_readiness) then .
         else .skip = false | .out += [$x] end)) as $r
    | ([$r.out[] | select((.f | not) and (.s | ac_heading))] | length) as $ac
    | if $ac > 1 or $r.n > 1 then {status: "ambiguous"}
      elif $ac == 0 then {status: "none"}
      else {status: "ok", body: ([$r.out[] | if .f then .s else (.s | norm | select(. != "")) end] | join("\n") + "\n")}
      end
  end;
'
input="$(</dev/stdin)" || die "could not read stdin" 6
if [ "$mode" = json ]; then
  res="$(jq -c "$prog"'
    if type == "object" and ((.description | type) | IN("string", "null")) then (.description // "") | scope
    else {status: "bad"} end' <<<"$input" 2>/dev/null)" || die "input is not JSON" 6
else
  res="$(jq -Rs -c "$prog scope" <<<"$input")" || die "jq failed" 6
fi
case "$(jq -r .status <<<"$res")" in
  ok) ;;
  empty) die "empty description" 2 ;;
  none) die "no Acceptance criteria heading" 3 ;;
  ambiguous) die "more than one Acceptance criteria heading or Readiness block" 5 ;;
  *) die "--json input must be an object with a string or null description" 6 ;;
esac

if command -v shasum >/dev/null 2>&1; then sum="$(jq -j .body <<<"$res" | shasum -a 256)"
elif command -v sha256sum >/dev/null 2>&1; then sum="$(jq -j .body <<<"$res" | sha256sum)"
else die "needs shasum or sha256sum" 4; fi
echo "${sum:0:32}"
