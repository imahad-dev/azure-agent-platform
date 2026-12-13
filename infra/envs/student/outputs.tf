output "agent_url" {
  description = "Direct app URL: only /healthz answers here, everything else needs the gateway."
  value       = "https://${azurerm_container_app.agent.ingress[0].fqdn}"
}

output "gateway_url" {
  value = "${azurerm_api_management.gw.gateway_url}/${azurerm_api_management_api.agent.path}"
}

output "tenant_keys" {
  description = "Subscription key per tenant: terraform output -json tenant_keys"
  sensitive   = true
  value       = { for k, s in azurerm_api_management_subscription.tenant : k => s.primary_key }
}
