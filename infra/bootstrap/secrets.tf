# Secrets for the workloads. Lives here, not in envs/student, because granting
# roles needs Owner: the CI identity is only Contributor, which can't assign roles.
# The secret value never touches Terraform state or CI: an admin sets it once with
#   az keyvault secret set --vault-name <key_vault_name output> -n llm-api-key --value <key>

resource "azurerm_key_vault" "platform" {
  name                       = "kv-aap-${local.suffix}"
  resource_group_name        = azurerm_resource_group.platform.name
  location                   = var.location
  tenant_id                  = data.azurerm_client_config.current.tenant_id
  sku_name                   = "standard"
  rbac_authorization_enabled = true
  soft_delete_retention_days = 7
  purge_protection_enabled   = false # student env must be deletable; enterprise turns it on
  tags                       = local.tags
}

# Identity the agent container app runs as. It can read secrets, nothing else.
resource "azurerm_user_assigned_identity" "agent" {
  name                = "id-aap-agent"
  resource_group_name = azurerm_resource_group.platform.name
  location            = var.location
  tags                = local.tags
}

resource "azurerm_role_assignment" "agent_secrets" {
  scope                = azurerm_key_vault.platform.id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.agent.principal_id
}

# The human running bootstrap can set secret values.
resource "azurerm_role_assignment" "me_secrets" {
  scope                = azurerm_key_vault.platform.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = data.azurerm_client_config.current.object_id
}
