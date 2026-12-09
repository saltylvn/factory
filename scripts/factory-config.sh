#!/usr/bin/env bash
# Factory static config: validate, get, drift (OPS-158). The file is parsed with jq, never sourced or evaluated.
# Usage:
#   factory-config.sh validate [file]            exit 0 ok; exit 2 naming the first bad path
#   factory-config.sh get <dot.path> [file]      print one scalar value; exit 2 if missing, not a scalar or file invalid
#   factory-config.sh drift [file] [agents-dir]  each agents/<agent>.md "model:" must equal its stage's model; exit 1 on drift
# Default file: $FACTORY_ROOT/ops/factory.json (FACTORY_ROOT defaults to the repo root).
# Ceilings mirror skills/dispatch/scripts/caps.sh: sprint/normal/express 25 60 4 8; eval 20 3 40 5.
set -euo pipefail
root="${FACTORY_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
die() { echo "factory-config.sh: $*" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || die "jq not found"

# Prints the first problem as "<path>: <reason>" or nothing when valid.
program='
def isint: type == "number" and . == floor;
def need($p; $f): (try getpath($p) catch null) as $v | if $v == null then ($p | map(tostring) | join(".")) + ": missing" else ($v | $f) end;
def pth($p): $p | map(tostring) | join(".");
def intchk($p; $hi): getpath($p) as $v
  | if $v == null then pth($p) + ": missing"
    elif ($v | isint | not) or $v < 1 or $v > $hi then pth($p) + ": must be an integer 1.." + ($hi | tostring)
    else empty end;
def datechk($p): getpath($p) as $v
  | if ($v | type) != "string" or ($v | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$") | not)
       or (try ($v + "T00:00:00Z" | fromdate | strftime("%Y-%m-%d")) catch "") != $v
    then pth($p) + ": must be a real YYYY-MM-DD date" else empty end;
def issuechk($p): getpath($p) as $v
  | if ($v | type) != "string" or ($v | test("^OPS-[0-9]+$") | not) then pth($p) + ": must be OPS-<n>" else empty end;
def stagechk($s): ["stages", $s] as $b
  | (getpath($b) | type) as $ty
  | if $ty != "object" then pth($b) + ": missing"
    else
      ( getpath($b + ["agent"]) as $a
        | if ($a | type) != "string" or ($a | test("^[a-z][a-z0-9-]*$") | not) then pth($b + ["agent"]) + ": must be an agent name (a-z, 0-9, -)" else empty end ),
      ( getpath($b + ["model"]) as $m
        | if ($m | type) != "string" or (["opus","sonnet","haiku"] | index($m) | not) then pth($b + ["model"]) + ": must be opus|sonnet|haiku" else empty end ),
      ( intchk($b + ["timeLimitMin"]; 120) )
    end;
def sets: [
  ("normal", "express", "sprint") as $m
  | ["caps", $m] as $b
  | (if (getpath($b) | type) != "object" then pth($b) + ": missing"
     else
       intchk($b + ["dailyBreacher"]; 25), intchk($b + ["dailyActions"]; 60),
       intchk($b + ["runBreacher"]; 4), intchk($b + ["runActions"]; 8),
       (if $m == "sprint" then datechk($b + ["until"]) else empty end)
     end)
];
[
  (if .version != 1 then "version: must be 1" else empty end),
  (sets[]),
  (if (.caps.eval | type) != "object" then "caps.eval: missing"
   else intchk(["caps","eval","runSentinel"]; 20), intchk(["caps","eval","runBreacher"]; 3),
        intchk(["caps","eval","dailyCases"]; 40), intchk(["caps","eval","dailyBreacher"]; 5) end),
  (if (.logIssues | type) != "object" then "logIssues: missing"
   else issuechk(["logIssues","dispatch"]), issuechk(["logIssues","eval"]) end),
  (if (.stages | type) != "object" then "stages: missing"
   else (("plan","build","check","review","research","dispatch") as $s | stagechk($s)) end)
] | first // empty'

validate_file() { # <file>; prints the problem and returns 1 if invalid
  local f="$1" bad
  [ -f "$f" ] || { echo "factory-config.sh: no such file: $f" >&2; return 2; }
  jq -e 'type == "object"' "$f" >/dev/null 2>&1 || { echo "factory-config.sh: not a JSON object: $f" >&2; return 2; }
  bad="$(jq -r "$program" "$f")" || { echo "factory-config.sh: could not check $f" >&2; return 2; }
  [ -z "$bad" ] || { echo "factory-config.sh: invalid $f: $bad" >&2; return 2; }
}

cmd="${1:-}"; [ $# -eq 0 ] || shift
case "$cmd" in
  validate)
    validate_file "${1:-$root/ops/factory.json}" || exit 2
    echo "factory config valid" ;;
  get)
    path="${1:-}"; [ -n "$path" ] || die "usage: get <dot.path> [file]"
    [[ "$path" =~ ^[A-Za-z][A-Za-z0-9]*(\.[A-Za-z][A-Za-z0-9]*)*$ ]] || die "bad path: $path"
    f="${2:-$root/ops/factory.json}"
    validate_file "$f" || exit 2
    jq -e -r --arg p "$path" 'getpath($p | split(".")) | if type == "object" or type == "array" or . == null then error("not a scalar") else . end' "$f" 2>/dev/null \
      || die "no scalar value at $path" ;;
  drift)
    f="${1:-$root/ops/factory.json}"; dir="${2:-$root/agents}"
    validate_file "$f" || exit 2
    rows="$(jq -r '.stages | to_entries[] | [.key, .value.agent, .value.model] | @tsv' "$f")" || die "could not read stages from $f"
    [ -n "$rows" ] || die "no stages in $f"
    rc=0
    while IFS=$'\t' read -r stage agent model; do
      af="$dir/$agent.md"
      if [ ! -f "$af" ]; then echo "drift: stages.$stage.agent '$agent' has no $af" >&2; rc=1; continue; fi
      # model: from the YAML frontmatter only (between the first two --- lines).
      have="$(awk 'NR==1 && $0=="---" {fm=1; next} fm && $0=="---" {exit} fm && /^model:/ {sub(/^model:[ \t]*/, ""); gsub(/[ \t\r"]/, ""); print; exit}' "$af")"
      if [ "$have" != "$model" ]; then
        echo "drift: stages.$stage.model is '$model' but $agent.md says '${have:-<none>}'" >&2; rc=1
      fi
    done <<<"$rows"
    [ "$rc" -eq 0 ] || exit 1
    echo "no drift" ;;
  *) die "usage: factory-config.sh validate [file] | get <dot.path> [file] | drift [file] [agents-dir]" ;;
esac
