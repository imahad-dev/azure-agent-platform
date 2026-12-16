import json
from types import SimpleNamespace

import pytest
from fastapi.testclient import TestClient

from app import main, store
from tests.conftest import FakeLLM, reply, tool_call
from tests.test_triage import TICKET


@pytest.fixture
def api():
    main.STORE = store.MemoryStore()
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


def test_each_request_logs_one_json_line_without_the_incident_text(api, capsys):
    llm = FakeLLM(tool_call("create_ticket", TICKET), reply("ok"))
    llm.responses[0].usage = SimpleNamespace(total_tokens=40)
    use(llm)
    api.post("/triage", json={"description": "secret customer detail"}, headers=A)
    out = capsys.readouterr().out
    events = [json.loads(line) for line in out.splitlines() if line.startswith("{")]
    call, drafted = events
    assert call["event"] == "agent_call" and call["agent"] == "triage" and call["tokens"] == 40
    assert call["tenant"] == "tenant-a" and drafted["severity"] == "sev2"
    assert "secret customer detail" not in out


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


A = {"X-Tenant": "tenant-a", "X-Caller-Id": "alice"}
B = {"X-Tenant": "tenant-b", "X-Caller-Id": "bob"}


def draft(api, headers) -> str:
    use(FakeLLM(tool_call("create_ticket", TICKET), reply("ok")))
    r = api.post("/triage", json={"description": "checkout slow"}, headers=headers)
    return r.json()["tickets"][0]["id"]


def test_tickets_are_isolated_per_tenant(api):
    tid = draft(api, A)
    assert [t["id"] for t in api.get("/tickets", headers=A).json()] == [tid]
    assert api.get("/tickets", headers=B).json() == []
    assert api.post(f"/tickets/{tid}/approve", headers=B).status_code == 404


def test_approval_is_audited_and_happens_once(api):
    tid = draft(api, A)
    r = api.post(f"/tickets/{tid}/approve", headers={**A, "X-Caller-Id": "carol"})
    t = r.json()
    assert r.status_code == 200 and t["status"] == "approved"
    assert t["created_by"] == "alice" and t["approved_by"] == "carol" and t["approved_at"]
    assert api.post(f"/tickets/{tid}/approve", headers=A).status_code == 409


def test_approve_rejects_malformed_ids(api):
    assert api.post("/tickets/..%2F..%2Fx/approve", headers=A).status_code in (404, 422)
    assert api.post("/tickets/ZZZZZZZZ/approve", headers=A).status_code == 422
