"""Model provider. Any OpenAI-compatible endpoint works, chosen by env vars only:
GitHub Models (default, free tier), Ollama locally, or Azure OpenAI in the enterprise env.
"""

import os
from functools import lru_cache

from openai import OpenAI


@lru_cache
def client() -> OpenAI:
    return OpenAI(
        base_url=os.getenv("LLM_BASE_URL", "https://models.github.ai/inference"),
        api_key=os.environ["LLM_API_KEY"],  # KeyError on first model call if unset, not a silent 401
    )


def model() -> str:
    return os.getenv("LLM_MODEL", "openai/gpt-4.1-mini")
