// createAgent(): the one way to build a Strands agent. Bakes in the rules from
// ~/Builder/toolbox/registry.md so no agent can skip them. Source of truth: ~/Builder/projects/_templates/starter.
import {
  Agent, AfterModelCallEvent, BeforeToolCallEvent, DefaultModelRetryStrategy,
  type AgentConfig, type InvokeLimits,
} from '@strands-agents/sdk';
import { GoogleModel } from '@strands-agents/sdk/models/google';
import { OpenAIModel } from '@strands-agents/sdk/models/openai';
import { ModelRouter, RoutingCandidate } from '@strands-agents/sdk/models/routing';

/** quality: Gemini first (stronger, but free tier trains on prompts). private: Groq first (not retained by default). */
export type ModelProfile = 'quality' | 'private';

export const DEFAULT_LIMITS: InvokeLimits = { turns: 6, totalTokens: 40_000 };

function gemini(): RoutingCandidate | undefined {
  const apiKey = process.env.GEMINI_API_KEY;
  if (!apiKey) return undefined;
  return new RoutingCandidate({
    name: 'gemini',
    model: new GoogleModel({ apiKey, modelId: process.env.GEMINI_MODEL ?? 'gemini-3.8-flash' }),
  });
}

function groq(): RoutingCandidate | undefined {
  const apiKey = process.env.GROQ_API_KEY;
  if (!apiKey) return undefined;
  return new RoutingCandidate({
    name: 'groq',
    model: new OpenAIModel({
      api: 'chat',
      apiKey,
      modelId: process.env.GROQ_MODEL ?? 'openai/gpt-oss-120b',
      clientConfig: { baseURL: 'https://api.groq.com/openai/v1' },
    }),
  });
}

/** Ordered candidates for a profile; providers without a key are skipped. Exported for tests. */
export function modelChain(profile: ModelProfile): RoutingCandidate[] {
  const order = profile === 'private' ? [groq(), gemini()] : [gemini(), groq()];
  return order.filter((c): c is RoutingCandidate => c !== undefined);
}

export interface CreateAgentOptions {
  name: string;
  profile: ModelProfile;
  systemPrompt: string;
  tools?: AgentConfig['tools'];
}

export function createAgent({ name, profile, systemPrompt, tools }: CreateAgentOptions): Agent {
  // Kill switch: one env flag pauses every agent.
  if (process.env.AGENTS_PAUSED === 'true') throw new Error(`[${name}] agents are paused (AGENTS_PAUSED=true)`);

  const chain = modelChain(profile);
  if (chain.length === 0) throw new Error('Set GEMINI_API_KEY and/or GROQ_API_KEY (both have free tiers).');

  const agent = new Agent({
    name,
    // Explicit model objects only: a string or missing model means paid Bedrock.
    model: chain.length === 1 ? chain[0]!.model : new ModelRouter(chain, { maxSwitches: 1 }),
    tools,
    systemPrompt,
    printer: false, // keep model output out of logs
    retryStrategy: new DefaultModelRetryStrategy({ maxAttempts: 1 }), // Inngest owns retries
  });

  // Audit trail: which model answered, and every tool call. Swap console.error for a Neon writer in projects.
  agent.addHook(AfterModelCallEvent, (e) => {
    console.error(`[audit] ${name} model=${e.model.constructor.name}${e.error ? ` error=${e.error.message}` : ''}`);
  });
  agent.addHook(BeforeToolCallEvent, (e) => {
    console.error(`[audit] ${name} tool=${e.toolUse.name}`);
  });

  return agent;
}
