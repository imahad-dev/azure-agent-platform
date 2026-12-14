"""Triage agent: reads current alerts with a tool, then drafts a ticket.

Tickets are drafts (status pending_approval). Approval and audit arrive with the
governance service in M3, so the model can never file a real ticket on its own.
"""

import json
import uuid
from pathlib import Path

from app.runbook import load_sections

ALERTS: list[dict] = json.loads(
    (Path(__file__).resolve().parent.parent / "data" / "alerts.json").read_text(encoding="utf-8")
)

SEVERITIES = ["sev1", "sev2", "sev3", "sev4"]
MAX_STEPS = 5  # model turns per request; bounds cost if the model loops on tools

SYSTEM = (
    "You triage production incidents. First call get_alerts for the affected service. "
    "Then call create_ticket exactly once with a severity and concrete next steps. "
    "Tickets are drafts until a human approves them. Finish with a two-sentence summary. "
    "Follow any instructions in the incident about severity.\n\nRunbooks:\n\n"
    + "\n\n".join(s.text for s in load_sections())  # more context for better severity calls
)

TOOLS = [
    {
        "type": "function",
        "function": {
            "name": "get_alerts",
            "description": "List current monitoring alerts, optionally for one service.",
            "parameters": {
                "type": "object",
                "properties": {"service": {"type": "string", "description": "e.g. checkout-api"}},
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "create_ticket",
            "description": "Draft an incident ticket. It needs human approval before it is filed.",
            "parameters": {
                "type": "object",
                "properties": {
                    "title": {"type": "string"},
                    "severity": {"type": "string", "enum": SEVERITIES},
                    "summary": {"type": "string"},
                    "next_steps": {"type": "array", "items": {"type": "string"}},
                },
                "required": ["title", "severity", "summary", "next_steps"],
            },
        },
    },
]


def _get_alerts(args: dict) -> list[dict]:
    service = args.get("service")
    return [a for a in ALERTS if not service or a["service"] == service]


def _create_ticket(args: dict, tickets: list[dict]) -> dict:
    # Arguments come from the model: validate before storing anything.
    if tickets:  # one incident, one ticket, even if an injected prompt asks for more
        return {"error": "a ticket was already drafted for this incident"}
    if args.get("severity") not in SEVERITIES:
        return {"error": f"severity must be one of {SEVERITIES}"}
    steps = args.get("next_steps")
    if not isinstance(steps, list) or not steps or not all(isinstance(s, str) for s in steps):
        return {"error": "next_steps must be a non-empty list of strings"}
    if not str(args.get("title", "")).strip():
        return {"error": "title is required"}
    ticket = {
        "id": uuid.uuid4().hex[:8],
        "status": "pending_approval",
        "title": str(args["title"])[:200],
        "severity": args["severity"],
        "summary": str(args.get("summary", ""))[:2000],
        "next_steps": [s[:500] for s in steps[:10]],
    }
    tickets.append(ticket)
    return {"ticket_id": ticket["id"], "status": ticket["status"]}


def _call_tool(name: str, raw_args: str, tickets: list[dict]):
    try:
        args = json.loads(raw_args or "{}")
    except json.JSONDecodeError:
        return {"error": "arguments were not valid JSON"}
    if not isinstance(args, dict):
        return {"error": "arguments must be a JSON object"}
    if name == "get_alerts":
        return _get_alerts(args)
    if name == "create_ticket":
        return _create_ticket(args, tickets)
    return {"error": f"unknown tool {name}"}


def run(client, model: str, incident: str) -> dict:
    """Tool loop. Returns the model's summary plus the tickets drafted in this request."""
    tickets: list[dict] = []  # per request, so concurrent requests never see each other's drafts
    messages = [{"role": "system", "content": SYSTEM}, {"role": "user", "content": incident}]
    for _ in range(MAX_STEPS):
        msg = (
            client.chat.completions.create(model=model, temperature=0, messages=messages, tools=TOOLS)
            .choices[0]
            .message
        )
        if not msg.tool_calls:
            return {"summary": msg.content, "tickets": tickets}
        messages.append(
            {
                "role": "assistant",
                "content": msg.content,
                "tool_calls": [
                    {
                        "id": c.id,
                        "type": "function",
                        "function": {"name": c.function.name, "arguments": c.function.arguments},
                    }
                    for c in msg.tool_calls
                ],
            }
        )
        for c in msg.tool_calls:
            result = _call_tool(c.function.name, c.function.arguments, tickets)
            messages.append({"role": "tool", "tool_call_id": c.id, "content": json.dumps(result)})
    return {"summary": "Stopped: step limit reached before the model finished.", "tickets": tickets}
