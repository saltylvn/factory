// CLI: npm start -- "question"
import { buildAnalyst } from './build-analyst.ts';
import { DEFAULT_LIMITS } from './create-agent.ts';

const { agent } = await buildAnalyst();
const question = process.argv.slice(2).join(' ') || 'Which project had the most CI failures per merged PR, and is it trending better or worse week over week?';
const result = await agent.invoke(question, {
  limits: DEFAULT_LIMITS, // bounded loop + cost cap
});

console.log(String(result));
console.error(`[audit] stopReason=${result.stopReason}`);
