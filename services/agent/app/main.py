"""Ops Copilot agent service: runbook Q&A and incident triage behind one HTTP API."""

import logging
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


class Question(BaseModel):
    question: str = Field(min_length=3, max_length=2000)


class Incident(BaseModel):
    description: str = Field(min_length=3, max_length=4000)


@app.exception_handler(openai.APIError)
async def model_provider_error(_: Request, exc: openai.APIError):
    log.warning("model provider error: %s", exc)
    return JSONResponse(status_code=502, content={"detail": "model provider error"})


@app.get("/healthz")
def healthz():
    return {"status": "ok", "runbook_sections": len(SECTIONS)}


@app.post("/runbook/ask")
def ask(body: Question, client: LLM):
    return runbook.answer(client, llm.model(), body.question, SECTIONS)


@app.post("/triage")
def run_triage(body: Incident, client: LLM, caller: CallerDep):
    result = triage.run(client, llm.model(), body.description)
    for t in result["tickets"]:
        t.update(created_by=caller.id, created_at=store.now())
        STORE.add(caller.tenant, t)
    return result


@app.get("/tickets")
def tickets(caller: CallerDep):
    return STORE.list(caller.tenant)


@app.post("/tickets/{ticket_id}/approve")
def approve(ticket_id: Annotated[str, Path(pattern="^[0-9a-f]{8}$")], caller: CallerDep):
    # The gateway only lets Tickets.Approve holders reach this route.
    try:
        return STORE.approve(caller.tenant, ticket_id, caller.id)
    except store.NotFound:
        raise HTTPException(404, "no such ticket for this tenant") from None
    except store.NotPending as exc:
        raise HTTPException(409, f"ticket is not pending approval ({exc})") from None
