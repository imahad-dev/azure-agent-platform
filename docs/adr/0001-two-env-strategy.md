# ADR 0001: Two environments from one codebase

**Status:** Accepted

## Context

The platform must show production-grade Azure design (private networking, APIM Standard v2, AKS, Azure OpenAI, multi-region). The only subscription available is Azure for Students: $100/year credit, no quota increases, a 5-region allowlist, usually 0 TPM of Azure OpenAI quota, and non-commercial use only.

## Decision

Every Terraform module takes feature flags (`enable_private_networking`, `apim_sku`, `enable_aks`, ...). Two root configurations use the same modules:

- `infra/envs/student`: paid features off. **Applied** by CD. Target: $0/month.
- `infra/envs/enterprise`: all features on. CI runs `validate`, `plan`, `checkov` and `infracost`. **Never applied.**

The LLM sits behind an OpenAI-compatible interface: a free model in student, Azure OpenAI in enterprise. App images, pipelines, policies and evals are identical across both.

## Consequences

- The enterprise design is proven correct (plan), secure (checkov) and costed (infracost) without spending money. It is **not** proven under real load, and this is stated openly.
- Flags add some module complexity. Every flag must be exercised by at least one env's `plan` in CI.
- An Azure Policy guard on the student resource group blocks paid SKUs, so a mistake fails at deploy time instead of on the bill.

## Implementation notes (M4)

- One module, `infra/modules/agent_platform`. Its flags are `apim_sku`, `network`, `zone_redundant`, `replicas` and the log caps; their defaults are the student values.
- The enterprise root builds its own foundation (VNet, private endpoints, vault, storage, Azure OpenAI). The student root borrows bootstrap's. The module takes both as plain inputs.
- checkov runs on `terraform show -json` of the plan, not on the `.tf` files, so every flag is resolved. Inline skip comments don't survive into plan JSON, so accepted findings live in `infra/envs/enterprise/.checkov.yaml` with a reason each.
- Not covered: Azure OpenAI uses key auth (in Key Vault) so the app stays identical across envs. Switching to managed identity is a small app change, left until the env is ever deployed.
