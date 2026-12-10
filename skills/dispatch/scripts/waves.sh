#!/usr/bin/env bash
# Parallel waves (OPS-61): route.sh's output on stdin -> {waves: [[action...]...], deferred, blocked} on stdout.
# Deterministic (jq only). Actions on different missions share a wave and start together; actions on the
# same mission go one per wave, in route.sh's printed order. A review's two Team checks (consecutive
# check actions on one mission) share a wave, so its Sentinel review lands in the next one.
# Within a wave, actions keep route.sh's printed order. Actions are copied unchanged (no fields added or
# dropped); deferred and blocked pass through. Caps are route.sh's: this script never adds or drops actions.
# Exit 2 = bad input.
set -euo pipefail

jq -ec '
  if type != "object" or (.actions | type) != "array" then error("bad routing output") else . end
  | if all(.actions[]; type == "object" and (.mission | type) == "string" and (.mission | test("^[A-Z]+-[0-9]+$"))
                       and (.action | type) == "string")
    then . else error("bad action") end
  | (reduce .actions[] as $a ({last: {}, out: []};
      .last[$a.mission] as $p
      | (if $p == null then 0
         elif $a.action == "check" and $p.action == "check" then $p.wave
         else $p.wave + 1 end) as $w
      | .last[$a.mission] = {wave: $w, action: $a.action}
      | .out += [{wave: $w, a: $a}])
    | .out) as $tagged
  | {waves: [range(0; ([$tagged[].wave] | max // -1) + 1) as $w | [$tagged[] | select(.wave == $w) | .a]],
     deferred: (.deferred // []), blocked: (.blocked // [])}
' 2>/dev/null || { echo "waves.sh: input must be route.sh output {actions:[...]}" >&2; exit 2; }
