"""Ticket store with an audit trail: who drafted each ticket, for which tenant, and who approved it.

Azure Table Storage when TICKETS_TABLE_ENDPOINT is set (managed identity, no keys), else in memory
for local runs and tests. Tickets are partitioned by tenant, so one tenant never sees another's.
"""

import json
import os
from datetime import UTC, datetime


class NotFound(Exception):
    pass


class NotPending(Exception):
    pass


def now() -> str:
    return datetime.now(UTC).isoformat(timespec="seconds")


class MemoryStore:
    def __init__(self):
        self.rows: dict[tuple[str, str], dict] = {}

    def add(self, tenant: str, ticket: dict) -> None:
        self.rows[(tenant, ticket["id"])] = dict(ticket)

    def list(self, tenant: str) -> list[dict]:
        return [dict(t) for (p, _), t in self.rows.items() if p == tenant]

    def approve(self, tenant: str, ticket_id: str, by: str) -> dict:
        t = self.rows.get((tenant, ticket_id))
        if t is None:
            raise NotFound(ticket_id)
        if t["status"] != "pending_approval":
            raise NotPending(t["status"])
        t.update(status="approved", approved_by=by, approved_at=now())
        return dict(t)


class TableStore:
    def __init__(self, endpoint: str, table: str = "tickets"):
        from azure.data.tables import TableClient
        from azure.identity import DefaultAzureCredential  # AZURE_CLIENT_ID picks the user-assigned identity

        self.table = TableClient(endpoint, table, credential=DefaultAzureCredential())

    @staticmethod
    def _to_ticket(e) -> dict:
        t = {k: v for k, v in e.items() if k not in ("PartitionKey", "RowKey")}
        t["next_steps"] = json.loads(t.get("next_steps") or "[]")
        return t

    def add(self, tenant: str, ticket: dict) -> None:
        entity = {**ticket, "PartitionKey": tenant, "RowKey": ticket["id"]}
        entity["next_steps"] = json.dumps(ticket["next_steps"])  # tables have no list type
        self.table.create_entity(entity)

    def list(self, tenant: str) -> list[dict]:
        rows = self.table.query_entities("PartitionKey eq @t", parameters={"t": tenant})
        return [self._to_ticket(e) for e in rows]

    def approve(self, tenant: str, ticket_id: str, by: str) -> dict:
        from azure.core import MatchConditions
        from azure.core.exceptions import ResourceModifiedError, ResourceNotFoundError

        try:
            e = self.table.get_entity(tenant, ticket_id)
        except ResourceNotFoundError as exc:
            raise NotFound(ticket_id) from exc
        if e["status"] != "pending_approval":
            raise NotPending(e["status"])
        e.update(status="approved", approved_by=by, approved_at=now())
        try:  # etag check: two approvers racing can't both win
            self.table.update_entity(
                e, etag=e.metadata["etag"], match_condition=MatchConditions.IfNotModified
            )
        except ResourceModifiedError as exc:
            raise NotPending("changed concurrently") from exc
        return self._to_ticket(e)


def from_env():
    endpoint = os.environ.get("TICKETS_TABLE_ENDPOINT")
    return TableStore(endpoint) if endpoint else MemoryStore()
