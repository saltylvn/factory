# Factory settings

The Factory's mode and each repo's setting. Dispatch reads this file as merged on the remote `main` branch
(`skills/dispatch/scripts/settings-main.sh <root> ops/factory-settings.md`), verified against its own git blob sha, then
pipes it into `skills/dispatch/scripts/settings.sh`. Format and rules: `playbook/patterns/modes.md`.

**Change it only through a pull request that the Commander merges.** This path is on `ops/risky-paths.txt`, so no
agent can merge a change to it. Moved here from the old tracker's document of the same name on 2026-12-10
(`playbook/decisions/2026-12-10-github-system-of-record.md`); the old document's last mirror had Express on for the
Factory and the War Room, which is not carried over: Express stays off until the identities, the guard, the evals and
the drill are done (`playbook/build-plan.md`). Product repos are `off` while the Factory comes first.

```json
{
  "version": 1,
  "mode": "guarded",
  "repos": {
    "saltylvn/the-factory": "guarded",
    "saltylvn/the-war-room": "guarded",
    "saltylvn/frisco": "guarded",
    "saltylvn/scope": "off",
    "saltylvn/atlas-optim": "off",
    "saltylvn/benchmark": "off",
    "saltylvn/handoff": "off"
  },
  "updatedAt": "2026-12-17T00:00:00Z"
}
```
