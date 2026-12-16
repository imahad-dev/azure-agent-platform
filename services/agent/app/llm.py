"""Model provider. Any OpenAI-compatible endpoint works, chosen by env vars only:
Groq (default, free tier), Ollama locally, or Azure OpenAI in the enterprise env.
"""

import os
from functools import lru_cache
from types import SimpleNamespace

from openai import OpenAI


@lru_cache
def client() -> OpenAI:
    key = os.getenv("LLM_API_KEY", "").strip()
    if not key:
        raise RuntimeError("LLM_API_KEY is empty: set it in .env (for Ollama any value works, e.g. 'ollama')")
    return OpenAI(base_url=os.getenv("LLM_BASE_URL", "https://api.groq.com/openai/v1"), api_key=key)


def model() -> str:
    return os.getenv("LLM_MODEL", "openai/gpt-oss-120b")


class Metered:
    """Wraps the OpenAI client and sums token usage: logged per request, and gated per task in CI."""

    def __init__(self, inner):
        self.inner = inner
        self.tokens = 0
        self.chat = SimpleNamespace(completions=SimpleNamespace(create=self._create))

    def _create(self, **kwargs):
        response = self.inner.chat.completions.create(**kwargs)
        usage = getattr(response, "usage", None)
        self.tokens += usage.total_tokens if usage else 0
        return response
