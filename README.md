# Azure Agent Platform

A governed platform for internal AI agents on Azure: Entra-authenticated API gateway, per-tenant spend caps, audit, eval and red-team gates in CI, all deployed from Terraform.

**One codebase, two environments** ([ADR 0001](docs/adr/0001-two-env-strategy.md)):

| | `envs/student` | `envs/enterprise` |
|---|---|---|
| Status | Deployed and running | Planned, security-scanned and cost-estimated in CI; not applied |
| Cost | $0/month | Infracost estimate: _TBD (M4)_ |

## Status

- [x] **M0 – Setup** (applied to the student subscription, southeastasia): state store, budget alert, policy guard, CI identity (`infra/bootstrap`)
- [x] **M1 – Agents run locally** (live in Docker on Groq's free gpt-oss-120b; tests green in CI): runbook and triage agents (`services/agent`)
- [x] **M2 – Student infra live** (agent on Container Apps, deployed by CI on every push to main): `infra/envs/student`
- [ ] M3 – APIM + governance
- [ ] M4 – Enterprise env validated
- [ ] M5 – CI/CD with eval and red-team gates
- [ ] M6 – Proof and polish

## M2: the student env on Azure

CI deploys on every push to `main` (`plan` on PRs). Nothing to run by hand after bootstrap:

- **Build:** the agent image goes to GHCR as `ghcr.io/<owner>/azure-agent-platform:<git sha>`.
- **Deploy:** Terraform (`infra/envs/student`) logs in with OIDC and applies: Log Analytics (capped at 0.1 GB/day), a Container Apps environment and the agent app, scaling 0 to 1 replica.
- **Secrets:** the app reads the LLM key from Key Vault at runtime with its own managed identity. The key is never in Terraform state, CI or the repo.
- **Access:** until APIM and Entra land in M3, ingress allows only the IPs in the `ALLOWED_IP_RANGES` repo variable.

One-time setup after bootstrap (`kv` is the bootstrap output `key_vault_name`):

```powershell
az keyvault secret set --vault-name <kv> -n llm-api-key --value <groq key>
gh variable set KEY_VAULT_NAME --body <kv>
gh variable set ALLOWED_IP_RANGES --body '["<your ip>/32"]'
```

The environment is created with `azapi` and `environmentMode = WorkloadProfiles`: Azure now creates new environments in Express mode by default, and Express can't use Key Vault references.

## M1: run the agents locally

One FastAPI service, two agents, any OpenAI-compatible model (Groq free tier by default, local Ollama, or Azure OpenAI later) chosen by env vars only:

- **Runbook agent** `POST /runbook/ask`: answers from `services/agent/runbooks/*.md`, citing the sections used. Questions no runbook covers get "no runbook covers this" without a model call.
- **Triage agent** `POST /triage`: calls `get_alerts`, then `create_ticket`. Tool arguments from the model are validated, the loop stops after 5 model turns, and tickets are only drafts (`pending_approval`) until the approval flow lands in M3. `GET /tickets` lists them.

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
