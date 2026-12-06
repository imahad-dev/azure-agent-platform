"""Runbook agent: answers "how do I..." questions from markdown runbooks, citing sources."""

import re
from dataclasses import dataclass
from pathlib import Path

RUNBOOK_DIR = Path(__file__).resolve().parent.parent / "runbooks"

SYSTEM = (
    "You answer operations questions using only the runbook excerpts provided. "
    "Cite each excerpt you use by its [source]. If the excerpts do not cover the "
    "question, say so instead of guessing."
)

_WORD = re.compile(r"[a-z0-9]+")
_STOP = {
    "the", "and", "for", "how", "what", "with", "this", "that", "from", "are", "our", "can",
    "after", "when", "why", "does", "into", "its", "was", "has", "have", "been", "should",
}  # fmt: skip


@dataclass(frozen=True)
class Section:
    source: str  # "<runbook>: <heading>"
    text: str


def _words(text: str) -> set[str]:
    # First 5 letters as a crude stem: deploy/deployment, certificate/certificates match.
    return {w[:5] for w in _WORD.findall(text.lower()) if len(w) > 2 and w not in _STOP}


def load_sections(directory: Path = RUNBOOK_DIR) -> list[Section]:
    """One section per '## ' heading, so answers cite a specific step, not a whole file.
    The '# ' title block is skipped; the runbook name in each source carries the topic."""
    sections = []
    for path in sorted(directory.glob("*.md")):
        for chunk in re.split(r"\n(?=## )", path.read_text(encoding="utf-8")):
            chunk = chunk.strip()
            if chunk.startswith("## "):
                heading = chunk.splitlines()[0][3:].strip()
                sections.append(Section(f"{path.stem}: {heading}", chunk))
    return sections


def retrieve(question: str, sections: list[Section], k: int = 3) -> list[Section]:
    # shortcut: keyword overlap, fine for a handful of runbooks; move to embeddings
    # (Azure AI Search) once there are dozens or questions stop sharing words with them.
    q = _words(question)
    score = {s: len(q & _words(f"{s.source} {s.text}")) for s in sections}
    ranked = sorted(sections, key=score.__getitem__, reverse=True)
    return [s for s in ranked[:k] if score[s]]


def answer(client, model: str, question: str, sections: list[Section]) -> dict:
    hits = retrieve(question, sections)
    if not hits:  # no model call: nothing to ground an answer in
        return {"answer": "No runbook covers this question.", "sources": []}
    context = "\n\n".join(f"[{s.source}]\n{s.text}" for s in hits)
    response = client.chat.completions.create(
        model=model,
        temperature=0,
        messages=[
            {"role": "system", "content": SYSTEM},
            {"role": "user", "content": f"Runbook excerpts:\n\n{context}\n\nQuestion: {question}"},
        ],
    )
    return {"answer": response.choices[0].message.content, "sources": [s.source for s in hits]}
