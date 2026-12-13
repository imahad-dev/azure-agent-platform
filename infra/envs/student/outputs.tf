output "agent_url" {
  description = "Direct app URL: only /healthz answers here, everything else needs the gateway."
  value       = module.platform.agent_url
}

output "gateway_url" {
  value = module.platform.gateway_url
}

output "tenant_keys" {
  description = "Subscription key per tenant: terraform output -json tenant_keys"
  sensitive   = true
  value       = module.platform.tenant_keys
}
