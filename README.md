# Azure Agent Platform

A governed platform for internal AI agents on Azure: Entra-authenticated API gateway, per-tenant spend caps, audit, eval and red-team gates in CI, all deployed from Terraform.

**One codebase, two environments** ([ADR 0001](docs/adr/0001-two-env-strategy.md)):

| | `envs/student` | `envs/enterprise` |
|---|---|---|
| Status | Deployed and running | Planned, security-scanned and cost-estimated in CI; not applied |
| Cost | $0/month | Infracost estimate: _TBD (M4)_ |

## Status

- [x] **M0 – Setup** (applied to the student subscription, southeastasia): state store, budget alert, policy guard, CI identity (`infra/bootstrap`)
- [ ] **M1 – Agents run locally** (code and tests done, green in CI; live Docker run against a free model pending): runbook and triage agents (`services/agent`)
- [ ] M2 – Student infra live
- [ ] M3 – APIM + governance
- [ ] M4 – Enterprise env validated
- [ ] M5 – CI/CD with eval and red-team gates
- [ ] M6 – Proof and polish

## M1: run the agents locally

One FastAPI service, two agents, any OpenAI-compatible model (GitHub Models free tier by default, Ollama, or Azure OpenAI later) chosen by env vars only:

- **Runbook agent** `POST /runbook/ask`: answers from `services/agent/runbooks/*.md`, citing the sections used. Questions no runbook covers get "no runbook covers this" without a model call.
- **Triage agent** `POST /triage`: calls `get_alerts`, then `create_ticket`. Tool arguments from the model are validated, the loop stops after 5 model turns, and tickets are only drafts (`pending_approval`) until the approval flow lands in M3. `GET /tickets` lists them.

```powershell
copy .env.example .env          # set LLM_API_KEY (a GitHub token with Models: read)
docker compose up --build
curl.exe -s localhost:8000/runbook/ask -H "Content-Type: application/json" -d '{\"question\": \"disk is full, how do I free space?\"}'
curl.exe -s localhost:8000/triage -H "Content-Type: application/json" -d '{\"description\": \"checkout-api is slow and timing out\"}'
```

Tests use a scripted fake model, so CI needs no token: `cd services/agent; uv run pytest`.

## M0: bootstrap (run once)

```powershell
az login
./scripts/find-allowed-regions.ps1              # pick a region from the list
cd infra/bootstrap
copy terraform.tfvars.example terraform.tfvars  # fill in subscription id, region, email
terraform init
terraform apply
terraform output                                # backend + CI login values
```

What it creates (all free or pennies):

- **Remote state:** Storage account with Entra-only auth (no access keys), versioning, 7-day soft delete.
- **Cost guard:** subscription budget ($5) emailing at 50% actual and 100% forecast.
- **Policy guard** on `rg-aap-student`: one region only, allowlisted resource types, Standard_LRS storage only, and a custom policy that denies any API Management tier except Consumption.
- **CI identity:** user-assigned managed identity with OIDC federated credentials. No client secrets anywhere. Contributor on the student RG only, Reader on the subscription for enterprise `plan`.
