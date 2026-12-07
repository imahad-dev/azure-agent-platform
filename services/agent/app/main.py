"""Ops Copilot agent service: runbook Q&A and incident triage behind one HTTP API."""

import logging
from typing import Annotated

import openai
from fastapi import Depends, FastAPI, HTTPException, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field

from app import llm, runbook, triage

log = logging.getLogger("agent")
app = FastAPI(title="Ops Copilot agent")

SECTIONS = runbook.load_sections()
# shortcut: in-memory and per replica, lost on restart; M3 moves drafts to the
# governance service (approval + audit), which persists them.
TICKETS: list[dict] = []


def get_llm() -> openai.OpenAI:
    try:
        return llm.client()
    except RuntimeError as exc:  # misconfiguration: say what to fix instead of a bare 500
        raise HTTPException(status_code=503, detail=str(exc)) from exc


LLM = Annotated[openai.OpenAI, Depends(get_llm)]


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
def run_triage(body: Incident, client: LLM):
    result = triage.run(client, llm.model(), body.description)
    TICKETS.extend(result["tickets"])
    return result


@app.get("/tickets")
def tickets():
    return TICKETS
