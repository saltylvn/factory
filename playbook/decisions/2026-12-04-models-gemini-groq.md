# Models: Gemini primary, Groq fallback, picked per agent profile
Date: 2026-12-04 · Status: accepted

## Decision
- Two free providers behind `createAgent()`: Gemini (`GoogleModel`) and Groq gpt-oss-120b (`OpenAIModel`, OpenAI-compatible endpoint), chained with Strands `ModelRouter` (`maxSwitches: 1`).
- Each agent declares a profile: `quality` = Gemini → Groq (non-sensitive data); `private` = Groq → Gemini (my personal data).
- No client, customer or health data from others on either free tier.

## Why
Gemini is stronger with long context and multimodal input, but its free tier trains on prompts. Groq is very fast and doesn't retain data by default, but has a tight daily token budget (~200K/day for gpt-oss-120b). A fallback chain survives free-tier rate limits.

## Alternatives considered
- Gemini only: simplest, but one rate limit stops every agent.
- Ollama local: private and unlimited, but 8 GB Mac is too small. Revisit with a 32 GB+ machine.
- Paid Claude or Gemini API: better terms for client data; only when scaling, with approval.
