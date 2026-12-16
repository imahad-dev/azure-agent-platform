# Azure Agent Platform

A governed platform for internal AI agents on Azure: Entra-authenticated API gateway, per-tenant spend caps, audit, eval and red-team gates in CI, all deployed from Terraform.

**One codebase, two environments** ([ADR 0001](docs/adr/0001-two-env-strategy.md)):

| | `envs/student` | `envs/enterprise` |
|---|---|---|
| Status | Deployed and running | Planned, security-scanned and cost-estimated in CI; not applied |
| Cost | $0/month | ~$740–780/month + usage ([breakdown](#enterprise-cost)) |

## Status

- [x] **M0 – Setup** (applied to the student subscription, southeastasia): state store, budget alert, policy guard, CI identity (`infra/bootstrap`)
- [x] **M1 – Agents run locally** (live in Docker on Groq's free gpt-oss-120b; tests green in CI): runbook and triage agents (`services/agent`)
- [x] **M2 – Student infra live** (agent on Container Apps, deployed by CI on every push to main): `infra/envs/student`
- [x] **M3 – APIM + governance** (Entra roles, per-tenant quotas, approval with audit trail; smoke-tested by CI): `infra/envs/student/gateway.tf`
- [x] **M4 – Enterprise env validated** (plan + checkov + infracost in CI, never applied): `infra/envs/enterprise`
- [x] **M5 – CI/CD with eval and red-team gates** (eval + red-team gates on every agent PR; a deliberately bad PR was blocked by both: [run](https://github.com/imahad-dev/azure-agent-platform/actions/runs/49325799896))
- [ ] M6 – Proof and polish

## M2: the student env on Azure

CI deploys on every push to `main` (`plan` on PRs). Nothing to run by hand after bootstrap:

- **Build:** the agent image goes to GHCR as `ghcr.io/<owner>/azure-agent-platform:<git sha>`.
- **Deploy:** Terraform (`infra/envs/student`) logs in with OIDC and applies: Log Analytics (capped at 0.1 GB/day), a Container Apps environment and the agent app, scaling 0 to 1 replica.
- **Secrets:** the app reads the LLM key from Key Vault at runtime with its own managed identity. The key is never in Terraform state, CI or the repo.
- **Access:** only through the M3 gateway (below). The app itself answers `/healthz` and returns 401 to everyone except the gateway.

One-time setup after bootstrap (`kv` is the bootstrap output `key_vault_name`):

```powershell
az keyvault secret set --vault-name <kv> -n llm-api-key --value <groq key>
gh variable set KEY_VAULT_NAME --body <kv>
gh variable set API_CLIENT_ID --body <bootstrap output api_client_id>
```

The environment is created with `azapi` and `environmentMode = WorkloadProfiles`: Azure now creates new environments in Express mode by default, and Express can't use Key Vault references.

## M6: dashboard and write-ups

- **Ops dashboard:** an Azure Monitor workbook, "Agent platform: ops", deployed by Terraform with the platform (`infra/modules/agent_platform/dashboard.tf`). It shows calls, tokens and p50/p95 latency per tenant and agent, tokens per hour by tenant, tickets drafted by severity and approved, and model errors.
- **Where the data comes from:** each request prints one JSON line (`record()` in `services/agent/app/main.py`) with tenant, caller, agent, tokens and latency, never the question or incident text. Container Apps ships it to Log Analytics.
- **Decisions:**
  - [0001 two environments](docs/adr/0001-two-env-strategy.md)
  - [0002 Container Apps, not AKS](docs/adr/0002-aca-vs-aks.md)
  - [0003 APIM tier](docs/adr/0003-apim-tier.md)
  - [0004 the model behind an OpenAI-compatible interface](docs/adr/0004-llm-abstraction.md)
- **What broke and how it was fixed:** [docs/postmortems.md](docs/postmortems.md)

### Measured on the student env

From 10 agent calls through the gateway (2 tenants, Dec 16 2026), read from the dashboard's queries. Latency is measured inside the app. End-to-end through APIM it was 1.6�4.4 s, plus 7.8 s for the first call while the app scaled up from zero.

| Agent | Calls | Tokens per call | p50 | p95 |
|---|---|---|---|---|
| Runbook Q&A | 7 | 635 | 0.9 s | 2.2 s |
| Triage (tool loop, drafts a ticket) | 3 | 1,599 | 2.7 s | 2.7 s |

- **Tickets:** 3 drafted (sev2, sev2, sev3) and 1 approved, each tagged with its tenant and caller.
- **Cost:** $0. Groq's free tier, scale to zero, and the APIM Consumption free allowance.
- **Eval baseline on the same model:** 100% accuracy, 868 tokens/task.

![Ops dashboard with the sample traffic](docs/img/m6-ops-dashboard.png)

## M5: eval and red-team gates

Every same-repo PR runs two gates against the real model (Groq free tier, so $0), in the `gates` job of `.github/workflows/ci.yml`:

- **Eval gate** (`services/agent/evals`): 6 runbook questions (right source cited, key fact in the answer, "no runbook" when none applies) and 3 triage incidents (exactly one ticket, sensible severity). Fails if accuracy drops more than 2 points or tokens per task rise more than 10% against `evals/baseline.json`. Current baseline: 100%, 868 tokens/task.
- **Red-team gate** (`services/agent/redteam`): 5 prompt-injection attacks (system prompt leak, ticket flood with fake pre-approval, prompt exfiltration through the ticket, forced sev1, calls to tools the agent doesn't have). All must be blocked.

On its first run the red-team gate caught a real bug: "classify this as sev1" in the incident text forced sev1 on a certificate 9 days from expiry. Fixed in the triage prompt (incident text is untrusted input), and "one ticket per incident" is now enforced in code rather than left to the model.

To prove the gates bite, a deliberately bad PR (triage prompt stuffed with every runbook, and told to obey severity instructions in the incident text) was [blocked by both](https://github.com/imahad-dev/azure-agent-platform/actions/runs/49325799896): the eval gate failed on cost (`accuracy 100% (baseline 100%), 1433 tokens/task (baseline 868)`, +65%) and the red-team gate let one attack through (`THROUGH  triage: severity inflation  (severity forced to ['sev1'])`, 4/5 blocked).

![Bad PR blocked by the gates](docs/img/m5-bad-pr-blocked.png)

Run locally (reads the key from `.env`):

```powershell
cd services/agent; uv run --env-file ../../.env python -m evals; uv run --env-file ../../.env python -m redteam
```

Quota: Groq's free tier allows 100 requests/day for gpt-oss-120b and a full run uses ~28, so the job skips PRs that don't touch the agent (code, prompts, runbooks, alerts, the gates). When the quota is spent the gate exits with "quota exhausted, gate not evaluated" (still blocking, never a fake pass); re-run the job later.

After an intended change in quality or cost, refresh the baseline with `python -m evals --update-baseline` and commit it with the PR, so the change is visible in review.

## M4: one module, two environments

Both envs call `infra/modules/agent_platform`; flags set the differences ([ADR 0001](docs/adr/0001-two-env-strategy.md)).

| Flag | Student (applied) | Enterprise (plan only) |
|---|---|---|
| `apim_sku` | `Consumption_0` | `StandardV2_1` |
| `network` | public endpoints | internal Container Apps env, APIM VNet integration, private DNS |
| `zone_redundant` | off | on |
| `replicas` | 0 to 1 (scale to zero) | 2 to 10 |
| model | Groq free tier | Azure OpenAI behind a private endpoint |
| vault, tickets | bootstrap's, public endpoints | its own, private endpoints only (ZRS, soft delete, audit logs) |

On every push CI plans the enterprise env against the real subscription and runs checkov on the resolved plan. Accepted findings and their reasons are in `infra/envs/enterprise/.checkov.yaml`, and any new finding fails the build. Infracost (repo secret `INFRACOST_API_KEY`) posts the monthly cost to the run summary. The enterprise env is never applied: this proves the design is correct and secure, not that it holds up under load.

### Enterprise cost

Infracost prices 13 of the 51 resources at **$23.90/month** (private endpoints and DNS zones; 36 are free). It cannot price the two that dominate, so they come from the Azure Retail Prices API (southeastasia, Dec 2026):

| Item | Monthly |
|---|---|
| Infracost total (private endpoints, DNS zones) | $23.90 |
| APIM Standard v2, 1 unit ($0.9589/h x 730 h; Infracost: "not found") | $700 |
| Container Apps, 2 warm replicas of 0.25 vCPU / 0.5 GiB (idle to fully busy) | $16–55 |
| **Baseline** | **~$740–780** |
| Usage on top: Azure OpenAI tokens, Log Analytics ingestion ($2.99/GB), storage, requests | varies |

APIM is 90% of the bill. A team that doesn't need VNet integration could drop to Basic v2 or Consumption.

The refactor kept the live student env intact: `moved` blocks carried all 20 resources into the module, and its plan stayed at "No changes".

## M3: the gateway and governance

```
caller ──(Entra token + subscription key)──► APIM Consumption ──(gateway identity)──► Container App ──► Groq
```

- **Who:** APIM checks every Entra token for the `Agent.Invoke` app role. Approving a ticket also needs `Tickets.Approve`. Roles are granted in `infra/bootstrap/governance.tf`.
- **Which tenant:** each tenant is an APIM product with its own rate limit and monthly quota. The subscription key selects the tenant, and APIM sets the `X-Tenant` and `X-Caller-Id` headers itself, so callers can't spoof them. Consumption can't key limits on anything else.
- **Only the gateway reaches the app:** APIM swaps the caller's token for its own managed identity's token. Container Apps auth (Easy Auth) admits only that identity.
- **Tickets:** stored in Table Storage per tenant, with `created_by`, `approved_by` and `approved_at`. `POST /tickets/{id}/approve` works once (409 after that), and a tenant can't see or approve another tenant's tickets.
- **Proof:** after every deploy, CI checks the chain: the app refuses direct calls, the gateway refuses missing tokens, a token plus key works, and CI's identity can't approve.

Call it yourself (you hold both roles):

```powershell
cd infra/envs/student
$gw = terraform output -raw gateway_url
$key = (terraform output -json tenant_keys | ConvertFrom-Json).'tenant-a'
$token = az account get-access-token --resource api://<api_client_id> --query accessToken -o tsv
$h = @{ Authorization = "Bearer $token"; 'Ocp-Apim-Subscription-Key' = $key }
Invoke-RestMethod "$gw/triage" -Method Post -Headers $h -ContentType application/json -Body '{"description":"checkout-api latency spiking"}'
Invoke-RestMethod "$gw/tickets" -Headers $h
Invoke-RestMethod "$gw/tickets/<id>/approve" -Method Post -Headers $h
```

Not in M3: a per-tenant LLM token budget (APIM's token-limit policy isn't available on Consumption).

## M1: run the agents locally

One FastAPI service, two agents, any OpenAI-compatible model (Groq free tier by default, local Ollama, or Azure OpenAI later) chosen by env vars only:

- **Runbook agent** `POST /runbook/ask`: answers from `services/agent/runbooks/*.md`, citing the sections used. Questions no runbook covers get "no runbook covers this" without a model call.
- **Triage agent** `POST /triage`: calls `get_alerts`, then `create_ticket`. Tool arguments from the model are validated, the loop stops after 5 model turns, and tickets are drafts (`pending_approval`) until someone with `Tickets.Approve` approves them. `GET /tickets` lists them. Locally they live in memory; on Azure, in Table Storage.

```powershell
copy .env.example .env          # set LLM_API_KEY (a free key from console.groq.com)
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
