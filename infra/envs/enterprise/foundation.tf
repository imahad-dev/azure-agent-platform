# What student borrows from bootstrap, built here privately: nothing below has a public endpoint.

# ---------- Network ----------
resource "azurerm_virtual_network" "platform" {
  name                = "vnet-aap-enterprise"
  resource_group_name = azurerm_resource_group.platform.name
  location            = var.location
  address_space       = ["10.20.0.0/16"]
  tags                = local.tags
}

resource "azurerm_subnet" "cae" {
  name                 = "snet-cae"
  resource_group_name  = azurerm_resource_group.platform.name
  virtual_network_name = azurerm_virtual_network.platform.name
  address_prefixes     = ["10.20.0.0/23"]
  delegation {
    name = "aca"
    service_delegation {
      name    = "Microsoft.App/environments"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
}

resource "azurerm_subnet" "apim" {
  name                 = "snet-apim"
  resource_group_name  = azurerm_resource_group.platform.name
  virtual_network_name = azurerm_virtual_network.platform.name
  address_prefixes     = ["10.20.2.0/27"]
  delegation {
    name = "apim-v2"
    service_delegation {
      name    = "Microsoft.Web/serverFarms"
      actions = ["Microsoft.Network/virtualNetworks/subnets/action"]
    }
  }
}

resource "azurerm_subnet" "endpoints" {
  name                 = "snet-endpoints"
  resource_group_name  = azurerm_resource_group.platform.name
  virtual_network_name = azurerm_virtual_network.platform.name
  address_prefixes     = ["10.20.3.0/27"]
}

# Default rules only (VNet-internal allowed, internet inbound denied); one NSG per subnet.
resource "azurerm_network_security_group" "subnet" {
  for_each            = { cae = azurerm_subnet.cae.id, apim = azurerm_subnet.apim.id, endpoints = azurerm_subnet.endpoints.id }
  name                = "nsg-aap-${each.key}"
  resource_group_name = azurerm_resource_group.platform.name
  location            = var.location
  tags                = local.tags
}

resource "azurerm_subnet_network_security_group_association" "subnet" {
  for_each                  = azurerm_network_security_group.subnet
  subnet_id                 = { cae = azurerm_subnet.cae.id, apim = azurerm_subnet.apim.id, endpoints = azurerm_subnet.endpoints.id }[each.key]
  network_security_group_id = each.value.id
}

# ---------- Private endpoints: one DNS zone per service, linked to the VNet ----------
locals {
  private_endpoints = {
    vault  = { resource_id = azurerm_key_vault.platform.id, subresource = "vault", zone = "privatelink.vaultcore.azure.net" }
    table  = { resource_id = azurerm_storage_account.data.id, subresource = "table", zone = "privatelink.table.core.windows.net" }
    openai = { resource_id = azurerm_cognitive_account.openai.id, subresource = "account", zone = "privatelink.openai.azure.com" }
  }
}

resource "azurerm_private_dns_zone" "pe" {
  for_each            = local.private_endpoints
  name                = each.value.zone
  resource_group_name = azurerm_resource_group.platform.name
  tags                = local.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "pe" {
  for_each            = local.private_endpoints
  name                = each.key
  private_dns_zone_id = azurerm_private_dns_zone.pe[each.key].id
  virtual_network_id  = azurerm_virtual_network.platform.id
}

resource "azurerm_private_endpoint" "pe" {
  for_each            = local.private_endpoints
  name                = "pe-aap-${each.key}"
  resource_group_name = azurerm_resource_group.platform.name
  location            = var.location
  subnet_id           = azurerm_subnet.endpoints.id
  tags                = local.tags

  private_service_connection {
    name                           = each.key
    private_connection_resource_id = each.value.resource_id
    subresource_names              = [each.value.subresource]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = each.key
    private_dns_zone_ids = [azurerm_private_dns_zone.pe[each.key].id]
  }
}

# ---------- Key Vault: holds the model key, set once by an operator ----------
resource "azurerm_key_vault" "platform" {
  name                          = "kv-aap-ent-${local.suffix}"
  resource_group_name           = azurerm_resource_group.platform.name
  location                      = var.location
  tenant_id                     = data.azurerm_client_config.current.tenant_id
  sku_name                      = "standard"
  rbac_authorization_enabled    = true
  purge_protection_enabled      = true
  soft_delete_retention_days    = 90
  public_network_access_enabled = false
  tags                          = local.tags

  network_acls {
    default_action = "Deny"
    bypass         = "AzureServices"
  }
}

resource "azurerm_role_assignment" "agent_secrets" {
  scope                = azurerm_key_vault.platform.id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.agent.principal_id
}

# ---------- Ticket store ----------
resource "azurerm_storage_account" "data" {
  name                            = "staapent${local.suffix}"
  resource_group_name             = azurerm_resource_group.platform.name
  location                        = var.location
  account_tier                    = "Standard"
  account_replication_type        = "ZRS" # survives a zone outage, like the app
  min_tls_version                 = "TLS1_2"
  shared_access_key_enabled       = false
  public_network_access           = "Disabled"
  allow_nested_items_to_be_public = false
  local_user_enabled              = false
  tags                            = local.tags

  blob_properties {
    delete_retention_policy {
      days = 30
    }
    container_delete_retention_policy {
      days = 30
    }
  }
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

# ---------- Azure OpenAI: replaces Groq, reachable only through its private endpoint ----------
resource "azurerm_cognitive_account" "openai" {
  name                          = "oai-aap-ent-${local.suffix}"
  resource_group_name           = azurerm_resource_group.platform.name
  location                      = var.location
  kind                          = "OpenAI"
  sku_name                      = "S0"
  custom_subdomain_name         = "oai-aap-ent-${local.suffix}"
  public_network_access_enabled = false
  # shortcut: key auth (key in Key Vault) keeps the app identical across envs; switch the app to
  # its managed identity and set local_auth_enabled = false when this env is ever deployed.
  local_auth_enabled = true
  tags               = local.tags

  identity {
    type = "SystemAssigned"
  }

  # Data-loss prevention: the account may not call out to any other host.
  outbound_network_access_restricted = true
  fqdns                              = []

  network_acls {
    default_action = "Deny"
  }
}

resource "azurerm_cognitive_deployment" "chat" {
  name                 = var.openai_model.name
  cognitive_account_id = azurerm_cognitive_account.openai.id

  model {
    format  = "OpenAI"
    name    = var.openai_model.name
    version = var.openai_model.version
  }

  sku {
    name     = "GlobalStandard"
    capacity = var.openai_model.capacity_k_tpm
  }
}

# Audit trail for the ticket store itself (reads, writes, deletes), next to the app's logs.
resource "azurerm_monitor_diagnostic_setting" "tickets" {
  name                       = "tickets-audit"
  target_resource_id         = "${azurerm_storage_account.data.id}/tableServices/default"
  log_analytics_workspace_id = module.platform.log_analytics_workspace_id

  dynamic "enabled_log" {
    for_each = ["StorageRead", "StorageWrite", "StorageDelete"]
    content {
      category = enabled_log.value
    }
  }
}
