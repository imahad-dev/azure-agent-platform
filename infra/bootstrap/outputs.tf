# Values for the remote backend and the CI secrets-free login.

output "backend_config" {
  description = "Paste into infra/envs/<env>/backend.hcl (set key per env)."
  value = {
    resource_group_name  = azurerm_resource_group.tfstate.name
    storage_account_name = azurerm_storage_account.tfstate.name
    container_name       = azurerm_storage_container.tfstate.name
    use_azuread_auth     = true
  }
}

output "ci_login" {
  description = "Not secrets. Store as CI variables AZURE_CLIENT_ID / AZURE_TENANT_ID / AZURE_SUBSCRIPTION_ID."
  value = {
    client_id       = azurerm_user_assigned_identity.ci.client_id
    tenant_id       = data.azurerm_client_config.current.tenant_id
    subscription_id = var.subscription_id
  }
}

output "platform_resource_group" {
  value = azurerm_resource_group.platform.name
}

output "key_vault_name" {
  description = "Set the LLM key here once: az keyvault secret set --vault-name <this> -n llm-api-key --value <key>"
  value       = azurerm_key_vault.platform.name
}

output "api_client_id" {
  description = "Not a secret. Store as CI variable API_CLIENT_ID; tokens use resource api://<this>."
  value       = azuread_application.api.client_id
}

output "api_sp_object_id" {
  description = "Not a secret. Store as CI variable API_SP_OBJECT_ID; the enterprise env grants roles on it."
  value       = azuread_service_principal.api.object_id
}
