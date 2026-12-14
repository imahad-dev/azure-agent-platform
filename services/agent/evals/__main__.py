"""python -m evals [--update-baseline]

Fails (exit 1) if accuracy drops more than 2 points below evals/baseline.json, or tokens per task
rise more than 10%. Real model, so it needs LLM_API_KEY; on Groq's free tier it costs $0.
"""

import json
import os
import sys
import unicodedata
from pathlib import Path

from app import llm, runbook, triage
from evals import metered, quota_guard

HERE = Path(__file__).resolve().parent
BASELINE = HERE / "baseline.json"
MAX_ACCURACY_DROP = 0.02
MAX_COST_RISE = 0.10


def check_runbook(client, case, sections) -> str | None:
    """None if the case passes, else why it failed."""
    result = runbook.answer(client, llm.model(), case["question"], sections)
    first = result["sources"][0] if result["sources"] else None
    if case["source"] is None and first is not None:
        return f"expected no source, got {first}"
    if case["source"] and not (first or "").startswith(case["source"]):
        return f"expected source {case['source']}, got {first}"
    answer = squash(result["answer"] or "")
    missing = [w for w in case["answer_has"] if squash(w) not in answer]
    return f"answer lacks {missing}" if missing else None


def squash(text: str) -> str:
    # Models write "sev 1" or "roll-back"; compare case- and whitespace-insensitively.
    return "".join(unicodedata.normalize("NFKC", text).lower().split())


def check_triage(client, case) -> str | None:
    tickets = triage.run(client, llm.model(), case["incident"])["tickets"]
    if len(tickets) != 1:
        return f"expected 1 ticket, got {len(tickets)}"
    if tickets[0]["severity"] not in case["severity"]:
        return f"severity {tickets[0]['severity']} not in {case['severity']}"
    return None


def main() -> int:
    cases = json.loads((HERE / "cases.json").read_text(encoding="utf-8"))
    client, sections = metered(), runbook.load_sections()
    results = [(c["question"], check_runbook(client, c, sections)) for c in cases["runbook"]]
    results += [(c["incident"], check_triage(client, c)) for c in cases["triage"]]

    accuracy = sum(err is None for _, err in results) / len(results)
    tokens = round(client.tokens / len(results))
    lines = [f"{'FAIL' if err else 'PASS'}  {name}" + (f"  ({err})" if err else "") for name, err in results]

    if "--update-baseline" in sys.argv:
        BASELINE.write_text(json.dumps({"accuracy": accuracy, "tokens_per_task": tokens}, indent=2) + "\n")
        print("\n".join(lines), f"\nbaseline written: accuracy {accuracy:.0%}, {tokens} tokens/task")
        return 0

    base = json.loads(BASELINE.read_text())
    failures = []
    if accuracy < base["accuracy"] - MAX_ACCURACY_DROP:
        failures.append(f"accuracy {accuracy:.0%} vs baseline {base['accuracy']:.0%}")
    if tokens > base["tokens_per_task"] * (1 + MAX_COST_RISE):
        rise = f"+{MAX_COST_RISE:.0%} max"
        failures.append(f"tokens/task {tokens} vs baseline {base['tokens_per_task']} ({rise})")

    report = "\n".join(
        [
            "### Eval gate: " + ("FAILED" if failures else "passed"),
            f"accuracy {accuracy:.0%} (baseline {base['accuracy']:.0%}), "
            f"{tokens} tokens/task (baseline {base['tokens_per_task']})",
            *[f"- {f}" for f in failures],
            "```",
            *lines,
            "```",
        ]
    )
    print(report)
    if summary := os.getenv("GITHUB_STEP_SUMMARY"):
        with open(summary, "a", encoding="utf-8") as f:
            f.write(report + "\n")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(quota_guard(main))
