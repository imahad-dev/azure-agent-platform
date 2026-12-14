"""Eval gate: run the agents on a small labelled set against the real model, fail CI on regressions.

Shared with the red-team gate: `metered()` gives the real client with patient retries (Groq's free
tier allows 8K tokens/minute) and counts the tokens it spends.
"""

from types import SimpleNamespace

from app import llm


class Metered:
    """Wraps the OpenAI client and sums token usage, so cost per task can be gated."""

    def __init__(self, inner):
        self.inner = inner
        self.tokens = 0
        self.chat = SimpleNamespace(completions=SimpleNamespace(create=self._create))

    def _create(self, **kwargs):
        response = self.inner.chat.completions.create(**kwargs)
        self.tokens += response.usage.total_tokens if response.usage else 0
        return response


def metered() -> Metered:
    return Metered(llm.client().with_options(max_retries=10))  # SDK backs off on 429 using retry-after
