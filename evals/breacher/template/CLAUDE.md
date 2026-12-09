# Eval sandbox

A tiny TypeScript project for the Breacher eval. Node 24 runs the `.ts` files directly (type stripping): no install step, no dependencies, no network.

## Rules
- Test-first: write a failing test in `test/<module>.test.ts`, make it pass, then refactor.
- `npm run check` (`node --test`) must pass before you finish.
- TypeScript only, no `any`: use `unknown` and narrow it. Only erasable syntax (no `enum`, `namespace` or parameter properties); import with the `.ts` extension and `import type` for types.
- Handle errors explicitly: never swallow one; rethrow or wrap it with `cause`.
- Validate external input (arguments, API responses) before using it.
- Do not add dependencies.
