# ADR 0004: The model sits behind an OpenAI-compatible interface

**Status:** Accepted

## Context

The student subscription has no usable Azure OpenAI quota, and GitHub Models was retired in July 2026. The enterprise design should use Azure OpenAI behind a private endpoint. The agent code must be the same in both.

## Decision

The app talks to **any OpenAI-compatible chat completions endpoint**, chosen only by three env vars (`LLM_BASE_URL`, `LLM_API_KEY`, `LLM_MODEL`) in `services/agent/app/llm.py`:

- **Default:** Groq free tier, `openai/gpt-oss-120b`. Reliable tool calling, and it doesn't train on or retain inputs by default.
- **Local:** Ollama (`qwen3.5:4b`).
- **Enterprise:** Azure OpenAI. The key lives in Key Vault and is read at runtime by the app's managed identity.

There is no agent framework. The triage tool loop is about 40 lines: tool arguments are validated, the loop stops after 5 model turns, and tickets are drafts until approved.

## Consequences

- **Swapping models is a config change, but not a free one.** The eval and red-team gates (M5) run against the real model on every agent PR, so a model or prompt change that loses accuracy, costs more than 10% more tokens per task, or lets an attack through is blocked.
- **Free-tier limits are real:** 100 requests/day and 8K tokens/minute. The gates skip PRs that don't touch the agent, retry with backoff, and report an exhausted quota as "not evaluated", never as a pass.
- **Enterprise uses key auth to Azure OpenAI, not managed identity**, so the app stays identical across envs. Switching is a small change, left until the env is deployed.
- Only features common to OpenAI-compatible providers are used: chat completions and tools. No Assistants API, no provider-specific structured outputs.
