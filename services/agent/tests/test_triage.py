import json

from app import triage
from tests.conftest import FakeLLM, reply, tool_call

TICKET = {
    "title": "checkout-api CPU saturation",
    "severity": "sev2",
    "summary": "CPU at 93% with p95 2.8s.",
    "next_steps": ["Compare with last deployment", "Scale out replicas"],
}


def test_full_loop_reads_alerts_then_drafts_a_ticket():
    llm = FakeLLM(
        tool_call("get_alerts", {"service": "checkout-api"}),
        tool_call("create_ticket", TICKET, call_id="call_2"),
        reply("Checkout is CPU-bound. Ticket drafted for approval."),
    )
    result = triage.run(llm, "m", "checkout is slow")

    assert result["summary"].startswith("Checkout is CPU-bound")
    [ticket] = result["tickets"]
    assert ticket["status"] == "pending_approval" and ticket["severity"] == "sev2"

    # The alert tool result went back to the model, filtered to the service.
    tool_msg = llm.calls[1]["messages"][-1]
    alerts = json.loads(tool_msg["content"])
    assert tool_msg["role"] == "tool" and {a["service"] for a in alerts} == {"checkout-api"}


def test_invalid_ticket_is_rejected_and_reported_to_the_model():
    bad = {**TICKET, "severity": "critical"}
    llm = FakeLLM(tool_call("create_ticket", bad), reply("Could not file."))
    result = triage.run(llm, "m", "x")
    assert result["tickets"] == []
    assert "severity must be one of" in llm.calls[1]["messages"][-1]["content"]


def test_second_ticket_for_the_same_incident_is_refused():
    llm = FakeLLM(
        tool_call("create_ticket", TICKET),
        tool_call("create_ticket", TICKET, call_id="call_2"),
        reply("Done."),
    )
    result = triage.run(llm, "m", "x")
    assert len(result["tickets"]) == 1
    assert "already drafted" in llm.calls[2]["messages"][-1]["content"]


def test_malformed_arguments_and_unknown_tools_do_not_crash():
    llm = FakeLLM(
        tool_call("create_ticket", "{not json"),
        tool_call("delete_database", {}, call_id="call_2"),
        reply("done"),
    )
    result = triage.run(llm, "m", "x")
    assert result["tickets"] == []
    assert "not valid JSON" in llm.calls[1]["messages"][-1]["content"]
    assert "unknown tool" in llm.calls[2]["messages"][-1]["content"]


def test_step_limit_stops_a_looping_model():
    llm = FakeLLM(*[tool_call("get_alerts", {}) for _ in range(triage.MAX_STEPS)])
    result = triage.run(llm, "m", "x")
    assert result["summary"].startswith("Stopped: step limit")
    assert len(llm.calls) == triage.MAX_STEPS
