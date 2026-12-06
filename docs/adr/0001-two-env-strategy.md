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
