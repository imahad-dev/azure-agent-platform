import pytest
from fastapi.testclient import TestClient

from app import main
from tests.conftest import FakeLLM, reply, tool_call
from tests.test_triage import TICKET


@pytest.fixture
def api():
    main.TICKETS.clear()
    yield TestClient(main.app)
    main.app.dependency_overrides.clear()


def use(llm):
    main.app.dependency_overrides[main.get_llm] = lambda: llm


def test_healthz(api):
    body = api.get("/healthz").json()
    assert body["status"] == "ok" and body["runbook_sections"] > 0


def test_ask(api):
    use(FakeLLM(reply("Roll back the revision.")))
    r = api.post("/runbook/ask", json={"question": "CPU high after a deployment"})
    assert r.status_code == 200 and r.json()["sources"]


def test_triage_stores_drafts(api):
    use(FakeLLM(tool_call("create_ticket", TICKET), reply("ok")))
    assert api.post("/triage", json={"description": "checkout slow"}).status_code == 200
    assert [t["status"] for t in api.get("/tickets").json()] == ["pending_approval"]


def test_missing_key_returns_503_with_the_fix(api, monkeypatch):
    monkeypatch.setenv("LLM_API_KEY", "")
    main.llm.client.cache_clear()
    r = api.post("/runbook/ask", json={"question": "disk is full"})
    main.llm.client.cache_clear()
    assert r.status_code == 503 and "LLM_API_KEY" in r.json()["detail"]


def test_input_is_validated(api):
    use(FakeLLM())  # no responses: a model call here would fail the test
    assert api.post("/runbook/ask", json={"question": ""}).status_code == 422
    assert api.post("/triage", json={"description": "x" * 5000}).status_code == 422
