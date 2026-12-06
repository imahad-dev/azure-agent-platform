# High CPU on an API service

## Symptoms
Alert `cpu_high` fires when average CPU stays above 85% for 10 minutes. Latency (p95) usually rises with it.

## Diagnose
1. Check whether request volume rose at the same time; if so, this is load, not a bug.
2. Compare with the last deployment time; a new revision is the most common cause.
3. Look at the slowest endpoints in App Insights for the same window.

## Mitigate
1. If traffic rose: scale out by raising the replica count.
2. If a deployment caused it: roll back to the previous revision.
3. If one endpoint is hot: apply a rate limit to it at the gateway.

## Escalate
Raise sev2 if p95 latency is above 2 seconds for customers; otherwise sev3.
