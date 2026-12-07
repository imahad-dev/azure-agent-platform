output "agent_url" {
  value = "https://${azurerm_container_app.agent.ingress[0].fqdn}"
}
