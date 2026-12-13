# M3 governance: the Entra API the gateway checks tokens against, and the ticket store.
# In bootstrap because both need rights CI doesn't have (creating Entra apps, assigning roles).

data "azuread_client_config" "current" {}

locals {
  azure_cli_client_id = "04b07795-8ddb-461a-bbee-02f9e1bf7b46" # well-known Azure CLI app id
}

resource "azuread_application" "api" {
  display_name = "aap-agent-api"
  owners       = [data.azuread_client_config.current.object_id]

  api {
    oauth2_permission_scope {
      id                         = "abe0c390-2cf3-4297-8d17-7ba6b252ca78"
      value                      = "user_impersonation"
      admin_consent_display_name = "Call the agent API"
      admin_consent_description  = "Call the agent API as the signed-in user."
    }
  }

  app_role {
    id                   = "9b46482b-c635-495f-8b8f-3eb97e07a45a"
    value                = "Agent.Invoke"
    display_name         = "Agent.Invoke"
    description          = "Call the runbook and triage agents and list tickets."
    allowed_member_types = ["User", "Application"]
  }

  app_role {
    id                   = "bdc460e4-898f-487b-b52d-bcdb703421b9"
    value                = "Tickets.Approve"
    display_name         = "Tickets.Approve"
    description          = "Approve draft tickets."
    allowed_member_types = ["User"]
  }

  lifecycle {
    # Set by azuread_application_identifier_uri below; without this every apply would remove it.
    ignore_changes = [identifier_uris]
  }
}

# api://<client id> is the URI tenants accept without a verified domain.
resource "azuread_application_identifier_uri" "api" {
  application_id = azuread_application.api.id
  identifier_uri = "api://${azuread_application.api.client_id}"
}

# Lets `az account get-access-token --resource api://<client id>` work with no consent prompt or secret.
resource "azuread_application_pre_authorized" "azure_cli" {
  application_id       = azuread_application.api.id
  authorized_client_id = local.azure_cli_client_id
  permission_ids       = [azuread_application.api.oauth2_permission_scope_ids["user_impersonation"]]
}

resource "azuread_service_principal" "api" {
  client_id                    = azuread_application.api.client_id
  owners                       = [data.azuread_client_config.current.object_id]
  app_role_assignment_required = true # only principals given a role can get a token for the API
}

resource "azuread_app_role_assignment" "me" {
  for_each            = toset(["Agent.Invoke", "Tickets.Approve"])
  app_role_id         = azuread_application.api.app_role_ids[each.key]
  principal_object_id = data.azuread_client_config.current.object_id
  resource_object_id  = azuread_service_principal.api.object_id
}

# CI smoke test calls the API through the gateway after each deploy.
resource "azuread_app_role_assignment" "ci" {
  app_role_id         = azuread_application.api.app_role_ids["Agent.Invoke"]
  principal_object_id = azurerm_user_assigned_identity.ci.principal_id
  resource_object_id  = azuread_service_principal.api.object_id
}

# ---------- Ticket store: Table Storage, Entra auth only ----------
resource "azurerm_storage_account" "data" {
  name                            = "staapdata${local.suffix}"
  resource_group_name             = azurerm_resource_group.platform.name
  location                        = var.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  min_tls_version                 = "TLS1_2"
  shared_access_key_enabled       = false
  allow_nested_items_to_be_public = false
  tags                            = local.tags
}

resource "azurerm_storage_table" "tickets" {
  name               = "tickets"
  storage_account_id = azurerm_storage_account.data.id
}

resource "azurerm_role_assignment" "agent_tables" {
  scope                = azurerm_storage_account.data.id
  role_definition_name = "Storage Table Data Contributor"
  principal_id         = azurerm_user_assigned_identity.agent.principal_id
}

# The gateway's identity lives here, not in the student env: the API requires a role assignment
# before Entra issues tokens for it, and only this Owner-run stack can grant Entra roles.
resource "azurerm_user_assigned_identity" "gateway" {
  name                = "id-aap-gateway"
  resource_group_name = azurerm_resource_group.platform.name
  location            = var.location
  tags                = local.tags
}

resource "azuread_app_role_assignment" "gateway" {
  app_role_id         = azuread_application.api.app_role_ids["Agent.Invoke"]
  principal_object_id = azurerm_user_assigned_identity.gateway.principal_id
  resource_object_id  = azuread_service_principal.api.object_id
}
