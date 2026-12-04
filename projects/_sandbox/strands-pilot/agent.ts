// Strands + DuckDB pilot: one bounded agent on Gemini with one read-only SQL tool.
// Usage rules from ~/Builder/toolbox/audits/strands-agents.md are applied inline (marked RULE).
import { tool } from '@strands-agents/sdk';
import { DuckDBInstance } from '@duckdb/node-api';
import { z } from 'zod';
import { createAgent, DEFAULT_LIMITS, type ModelProfile } from './create-agent.ts';

const profile = (process.env.AGENT_PROFILE ?? 'quality') as ModelProfile;

// DuckDB in memory: load the CSV, then lock the database so model-written SQL can't touch files.
const db = await DuckDBInstance.create(':memory:');
const conn = await db.connect();
await conn.run(`CREATE TABLE builds AS SELECT * FROM read_csv_auto('data/builds.csv')`);
await conn.run(`SET enable_external_access = false`);
await conn.run(`SET lock_configuration = true`);

const READ_ONLY = /^\s*(select|with)\b[^;]*;?\s*$/i;

const querySql = tool({
  name: 'query_builds',
  description:
    'Run one read-only DuckDB SQL query (SELECT or WITH) on table builds(project, week, commits, prs_merged, ci_failures). Returns rows as JSON.',
  inputSchema: z.object({ sql: z.string().max(2000) }),
  callback: async ({ sql }) => {
    if (!READ_ONLY.test(sql)) return { error: 'Only a single SELECT/WITH statement is allowed.' };
    console.error(`[audit] query_builds: ${sql.replace(/\s+/g, ' ')}`); // RULE: log agent actions
    const reader = await conn.runAndReadAll(sql);
    return { rows: reader.getRowObjectsJson().slice(0, 50) };
  },
});

const agent = createAgent({
  name: 'build-analyst',
  profile, // build stats aren't sensitive, so 'quality' (Gemini first) by default
  tools: [querySql],
  systemPrompt:
    'You are a build-health analyst. Use query_builds to answer from data only. Reply in 3 bullets max, with numbers.',
});

const question = process.argv.slice(2).join(' ') || 'Which project had the most CI failures per merged PR, and is it trending better or worse week over week?';
const result = await agent.invoke(question, {
  limits: DEFAULT_LIMITS, // bounded loop + cost cap
});

console.log(String(result));
console.error(`[audit] stopReason=${result.stopReason}`);
