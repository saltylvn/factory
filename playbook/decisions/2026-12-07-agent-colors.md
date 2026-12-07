# Agent colors: one color per agent, Teams take a tint of their lead
Date: 2026-12-07 · Status: accepted (Commander)

## Decision
Every Factory agent has one color, used wherever agents are drawn (War Room, diagrams, docs):

| Agent | Color | War Room token |
| -- | -- | -- |
| Commander (me) | green `#629c5b` | `green` |
| Overwatch | black `#1d1d1d` (light ink in dark mode) | `ink` |
| Planner | yellow `#ffac00` | `yellow` |
| Recon | purple `#a98bd9` | `purple` |
| Breacher | blue `#78afd7` | `blue` |
| Sentinel | red `#e94826` | `red` |
| Operators | pink `#e58fb5` | `pink` |
| Team Alpha, Team Bravo | tint of the agent leading them: light blue `#cfe3f2` under Breacher, light red `#f8c8bc` under Sentinel | `blue-tint`, `red-tint` |

- Colors name agents, not stages. Stage cards are neutral.
- A color is never the only signal: the agent's name is always shown next to it.
- Dark text (`#0b0b0b`) on every fill except Overwatch (light text). All pairs meet WCAG AA.

## Why
One glance says who holds a piece of work. Teams are subagents, so they share their lead's color as a tint instead of adding a new hue.

## Alternatives considered
- By agent type (pairs share a color, 4 existing fills): fewer colors, but Planner and Recon, and Breacher and Teams, looked identical.
- Breacher Cloudflare orange `#ff4801`: too close to Sentinel red; reverted.
- Teal for Teams: rejected by the Commander.
