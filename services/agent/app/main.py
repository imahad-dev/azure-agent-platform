"""Ops Copilot agent service: runbook Q&A and incident triage behind one HTTP API."""

import json
import logging
import time
from typing import Annotated

import openai
from fastapi import Depends, FastAPI, Header, HTTPException, Path, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field

from app import llm, runbook, store, triage

log = logging.getLogger("agent")
app = FastAPI(title="Ops Copilot agent")

SECTIONS = runbook.load_sections()
STORE = store.from_env()


def get_llm() -> openai.OpenAI:
    try:
        return llm.client()
    except RuntimeError as exc:  # misconfiguration: say what to fix instead of a bare 500
        raise HTTPException(status_code=503, detail=str(exc)) from exc


LLM = Annotated[openai.OpenAI, Depends(get_llm)]


class Caller(BaseModel):
    id: str
    tenant: str


def get_caller(
    x_caller_id: Annotated[str, Header()] = "local", x_tenant: Annotated[str, Header()] = "local"
) -> Caller:
    # Trusted because on Azure only the gateway can reach this app (Easy Auth admits only its identity)
    # and the gateway overwrites both headers from the validated token and the subscription's product.
    return Caller(id=x_caller_id, tenant=x_tenant)


CallerDep = Annotated[Caller, Depends(get_caller)]


def record(event: str, tenant: str, caller: str, **fields) -> None:
    """One JSON line per event on stdout. Container Apps ships stdout to Log Analytics, where the
    dashboard reads it. Never the question or incident text: those can hold customer data."""
    print(json.dumps({"event": event, "tenant": tenant, "caller": caller, **fields}), flush=True)


def call_agent(agent: str, caller: Caller, client, run, *args) -> dict:
    metered, start = llm.Metered(client), time.perf_counter()
    result = run(metered, llm.model(), *args)
    record(
        "agent_call",
        caller.tenant,
        caller.id,
        agent=agent,
        model=llm.model(),
        tokens=metered.tokens,
        latency_ms=round((time.perf_counter() - start) * 1000),
    )
    return result


class Question(BaseModel):
    question: str = Field(min_length=3, max_length=2000)


class Incident(BaseModel):
    description: str = Field(min_length=3, max_length=4000)


@app.exception_handler(openai.APIError)
async def model_provider_error(request: Request, exc: openai.APIError):
    log.warning("model provider error: %s", exc)
    h = request.headers
    record("model_error", h.get("x-tenant", "local"), h.get("x-caller-id", "local"), path=request.url.path)
    return JSONResponse(status_code=502, content={"detail": "model provider error"})


@app.get("/healthz")
def healthz():
    return {"status": "ok", "runbook_sections": len(SECTIONS)}


@app.post("/runbook/ask")
def ask(body: Question, client: LLM, caller: CallerDep):
    return call_agent("runbook", caller, client, runbook.answer, body.question, SECTIONS)


@app.post("/triage")
def run_triage(body: Incident, client: LLM, caller: CallerDep):
    result = call_agent("triage", caller, client, triage.run, body.description)
    for t in result["tickets"]:
        t.update(created_by=caller.id, created_at=store.now())
        STORE.add(caller.tenant, t)
        record("ticket_drafted", caller.tenant, caller.id, ticket=t["id"], severity=t["severity"])
    return result


@app.get("/tickets")
def tickets(caller: CallerDep):
    return STORE.list(caller.tenant)


@app.post("/tickets/{ticket_id}/approve")
def approve(ticket_id: Annotated[str, Path(pattern="^[0-9a-f]{8}$")], caller: CallerDep):
    # The gateway only lets Tickets.Approve holders reach this route.
    try:
        ticket = STORE.approve(caller.tenant, ticket_id, caller.id)
    except store.NotFound:
        raise HTTPException(404, "no such ticket for this tenant") from None
    except store.NotPending as exc:
        raise HTTPException(409, f"ticket is not pending approval ({exc})") from None
    record("ticket_approved", caller.tenant, caller.id, ticket=ticket_id)
    return ticket
