# ADR 0003: API Management tier per environment

**Status:** Accepted

## Context

Every call goes through API Management (APIM). It checks Entra app roles, picks the tenant from the subscription key, enforces per-tenant rate limits and quotas, and calls the app with its own managed identity. Which tier to use drives both what is possible and most of the bill.

## Decision

| | Student | Enterprise |
|---|---|---|
| SKU | `Consumption_0` | `StandardV2_1` |
| Why | Per-call billing with a free monthly allowance, so $0 when idle | VNet integration to reach the internal Container Apps env |
| Enforced by | Custom Azure Policy that denies any other APIM SKU in the student RG | Plan only, never applied |

## Consequences

- **Cost:** Standard v2 is about $700/month, about 90% of the enterprise baseline (~$740–780). A team that doesn't need VNet integration could use Basic v2 or Consumption and save most of it.
- **Consumption limits that shape the design:**
  - Rate limits and quotas can only be keyed on the subscription, so each tenant is an APIM product.
  - The LLM token-limit policy isn't available, so there's no per-tenant token budget at the gateway. Token spend per tenant is visible on the M6 dashboard instead.
- **Policy guard:** a mistaken SKU change in the student env fails at deploy time, not on the bill.
- Infracost can't price Standard v2 ("not found"). The $700 figure comes from the Azure Retail Prices API and is recorded in the README.
