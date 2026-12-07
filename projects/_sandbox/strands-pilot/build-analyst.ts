// build-analyst: the pilot agent. One read-only DuckDB tool over data/builds.csv.
import { tool } from '@strands-agents/sdk';
import { DuckDBInstance, type DuckDBConnection } from '@duckdb/node-api';
import { z } from 'zod';
import { createAgent, type ModelProfile, type ModelSettings } from './create-agent.ts';

export async function buildAnalyst(
  profile: ModelProfile = (process.env.AGENT_PROFILE ?? 'quality') as ModelProfile,
  settings?: ModelSettings,
) {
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
    settings,
    systemPrompt:
      'You are a build-health analyst. Use query_builds to answer from data only. Reply in 3 bullets max, with numbers.',
  });
  return { agent, conn: conn as DuckDBConnection };
}
