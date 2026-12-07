"""Model provider. Any OpenAI-compatible endpoint works, chosen by env vars only:
GitHub Models (default, free tier), Ollama locally, or Azure OpenAI in the enterprise env.
"""

import os
from functools import lru_cache

from openai import OpenAI


@lru_cache
def client() -> OpenAI:
    key = os.getenv("LLM_API_KEY", "").strip()
    if not key:
        raise RuntimeError("LLM_API_KEY is empty: set it in .env (for Ollama any value works, e.g. 'ollama')")
    return OpenAI(base_url=os.getenv("LLM_BASE_URL", "https://models.github.ai/inference"), api_key=key)


def model() -> str:
    return os.getenv("LLM_MODEL", "openai/gpt-4.1-mini")
