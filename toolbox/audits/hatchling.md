# Audit: hatchling

Date: 2026-12-18 · For: Frisco build backend (came in with GH-245, saltylvn/frisco#2) · Audited from PyPI metadata only; **awaiting Commander sign-off**

## Verdict
Adopt (build backend only). PyPA's standard backend, MIT, small dependency set.

## Package facts
- Frisco pins 1.27.0 (released 2024-12-15). Latest is 1.33.0. Bump to a current release in a later Frisco PR, after the usual 7-day cooldown.
- License MIT. Deps: packaging, pathspec, pluggy, tomlkit, trove-classifiers (plus tomli below Python 3.11).

## Not checked
Source, advisories and build hooks at the pinned version. A build backend runs at build time only and never ships in the runtime image.

## Usage rules
Pin it in `[build-system] requires`, and keep it out of runtime dependencies.
