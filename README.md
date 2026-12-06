# Azure Agent Platform

A governed platform for internal AI agents on Azure: Entra-authenticated API gateway, per-tenant spend caps, audit, eval and red-team gates in CI, all deployed from Terraform.

**One codebase, two environments** ([ADR 0001](docs/adr/0001-two-env-strategy.md)):

| | `envs/student` | `envs/enterprise` |
|---|---|---|
| Status | Deployed and running | Planned, security-scanned and cost-estimated in CI; not applied |
| Cost | $0/month | Infracost estimate: _TBD (M4)_ |

## Status

- [x] **M0 – Setup** (applied to the student subscription, southeastasia): state store, budget alert, policy guard, CI identity (`infra/bootstrap`)
- [ ] M1 – Agents run locally
- [ ] M2 – Student infra live
- [ ] M3 – APIM + governance
- [ ] M4 – Enterprise env validated
- [ ] M5 – CI/CD with eval and red-team gates
- [ ] M6 – Proof and polish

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
