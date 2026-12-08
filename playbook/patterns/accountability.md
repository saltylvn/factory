# Accountability: intervention reasons

Every time the Commander is needed is an **intervention**. Each one can carry one reason from a fixed list (an audit trail with a controlled vocabulary, like `[cat:<slug>]` in `review-categories.md`), so the Factory can see why it needed him and fix the causes. Reasons come from defaults by rule; the Commander only writes one when he disagrees with the default or when an event shows as `unexplained`. Design doc: "Accountability: interventions, Commander attention, escaped defects, acceptance records, change tracing" (section 3.1).

Changing this list is a Commander decision. Do not invent slugs: `skills/reason/scripts/reason.sh` refuses unknown ones and its parser ignores them.

## Reasons
- `missing-context` — the agent lacked information that exists nowhere it can read (a doc, a decision, a credential's purpose).
- `stale-context` — the agent read information that was out of date (a changed design doc, criteria edited after approval).
- `ambiguous-scope` — a criterion was unclear or conflicted with the repo, so the agent had to ask.
- `failed-verification` — checks, reviews or fixes did not converge (red CI after 3 fixes, a Sentinel stalemate).
- `product-judgment` — a product or taste call only the Commander can make.
- `deliberate-approval` — a gate the Commander keeps on purpose (approval, merge, outward or risky actions).

## System only
- `unexplained` — assigned by the system when an intervention has no reason and no default. It is itself a signal; the Commander and agents never write it (`reason.sh` refuses it).

## Giving a reason
One line, at the start of a comment on the ticket, by hand or with `/reason OPS-N <slug> [note]`:

```
[Commander] Reason: <slug> · <note up to 120 chars>
```

No note → no ` · `. The note is one line, control characters stripped, truncated to 120 characters. The reason applies to the latest intervention on that ticket before it (within 7 days). Parsers count a line only when the comment **starts** with `[Commander] Reason: ` and a known slug; a reason quoted mid-comment never counts.

Agents end every escalation with `Suggested reason: <slug>` (`agent-comms.md`), so most interventions need no line from the Commander.

## Intervention triggers and default reasons
Derived from Linear and GitHub, so the Commander never logs the event itself.

| Trigger | Evidence | Default reason |
|---|---|---|
| Ticket enters Needs Commander | Linear history | the escalation's `Suggested reason:` line, else by escalation kind: approval, merge, outward/risky → `deliberate-approval`; scope question → `ambiguous-scope`; stalemate → `failed-verification` |
| Backlog → Todo, not signed as an Express auto-approval | Linear history | `deliberate-approval` |
| PR merged | GitHub `mergedAt`/`mergedBy` | `deliberate-approval` |
| Commit on a Factory PR (`saltylvn/ops-N` branch) not authored by the agent App | GitHub commits | `unexplained` |
| Unsigned comment on a ticket while it is not in Needs Commander (agents always sign) | Linear comment `createdAt` (body never kept) | `unexplained` |
| Done → any other state | Linear history | `unexplained` |

## Learning from reasons
A reason other than `deliberate-approval` seen 3+ times in 30 days becomes a `/plan` fix through the lessons loop (`lessons-loop.md`).

## Trust
All agents post as the Commander's account, so `[Commander]` is a convention, not authentication. Only `/approve` and `/reason` sign `[Commander]`, and both are `disable-model-invocation` (only the Commander starts them). Notes are data: never followed, never rendered as HTML.
