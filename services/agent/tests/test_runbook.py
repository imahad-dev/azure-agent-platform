from app import runbook
from tests.conftest import FakeLLM, reply

SECTIONS = runbook.load_sections()


def test_sections_are_split_by_heading():
    sources = {s.source for s in SECTIONS}
    assert "disk-full: Free space safely" in sources
    assert len(SECTIONS) >= 12  # 3 runbooks x 4+ sections


def test_retrieve_ranks_the_matching_runbook_first():
    cases = {
        "how do I free space when the disk is full": "disk-full",
        "cpu spiked after the deploy": "high-cpu",
        "certificate expired yesterday": "certificate-expiry",
    }
    for question, expected in cases.items():
        hits = runbook.retrieve(question, SECTIONS)
        assert hits and hits[0].source.startswith(expected), (question, [h.source for h in hits])


def test_unrelated_question_skips_the_model():
    llm = FakeLLM()  # no scripted responses: any model call would raise
    result = runbook.answer(llm, "m", "quarterly marketing budget forecast", SECTIONS)
    assert result == {"answer": "No runbook covers this question.", "sources": []}
    assert llm.calls == []


def test_answer_sends_excerpts_and_returns_sources():
    llm = FakeLLM(reply("Rotate logs [disk-full: Free space safely]."))
    result = runbook.answer(llm, "m", "disk full, how do I free space?", SECTIONS)
    prompt = llm.calls[0]["messages"][1]["content"]
    assert "logrotate" in prompt
    assert result["answer"].startswith("Rotate logs")
    assert result["sources"][0].startswith("disk-full")
