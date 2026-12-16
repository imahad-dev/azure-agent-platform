# ADR 0002: Container Apps, not AKS, for the agent runtime

**Status:** Accepted

## Context

The platform runs one stateless HTTP service (two agents behind FastAPI). It must cost $0 when idle in the student subscription, and the enterprise design must support private networking and zone redundancy. AKS is the usual "production" answer, and the build plan considered a short AKS demo.

## Decision

Run the agent on **Azure Container Apps** in both envs, through one shared module:

- **Student:** Consumption workload profile, 0 to 1 replica. No compute bill when idle.
- **Enterprise:** internal environment in the VNet, zone redundant, 2 to 10 replicas.

AKS is not built. `extra_allowed_resource_types` in bootstrap can temporarily allow `managedClusters` if a demo is ever recorded. It stays off by default.

## Why

- **Cost:** AKS bills for nodes around the clock (and for the control plane on Standard tier). Container Apps scales to zero, which is the only way the student env stays at $0.
- **Fit:** one stateless container. There are no operators, sidecars, DaemonSets or custom networking that would need Kubernetes.
- **Built-in pieces used:** Easy Auth admits only the gateway's identity, Key Vault secret references deliver the LLM key, and stdout goes to Log Analytics (the M6 dashboard reads it). On AKS each of these is a component to install and run.

## Consequences

- Less control over scheduling, node pools and the network data path than AKS. If the platform grows to many services, GPU inference or a service mesh, revisit this.
- Environments must be created with `environmentMode = WorkloadProfiles` through `azapi`, because Express mode, the new default, can't use Key Vault references and azurerm 5.x can't set the mode (see postmortems).
- The CV claim is "Container Apps in production design", not "AKS in production".
