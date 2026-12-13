# The agent on Container Apps, with its logs. Shared by every env; flags set the differences.

resource "azurerm_log_analytics_workspace" "platform" {
  name                = var.names.log
  resource_group_name = var.resource_group_name
  location            = var.location
  sku                 = "PerGB2018"
  retention_in_days   = var.log_retention_days
  daily_quota_gb      = var.log_daily_quota_gb
  tags                = var.tags
}

# azapi, not azurerm: Azure now creates environments in "Express" mode unless
# environmentMode is set, and Express can't use Key Vault secret references.
# azurerm 5.x has no argument for the mode. Consumption profile: scale to zero, no fixed fee.
resource "azapi_resource" "cae" {
  type      = "Microsoft.App/managedEnvironments@2026-07-01"
  name      = var.names.cae
  parent_id = var.resource_group_id
  location  = var.location
  tags      = var.tags

  body = {
    properties = merge(
      {
        environmentMode  = "WorkloadProfiles"
        workloadProfiles = [{ name = "Consumption", workloadProfileType = "Consumption" }]
        appLogsConfiguration = {
          destination = "log-analytics"
          logAnalyticsConfiguration = {
            customerId = azurerm_log_analytics_workspace.platform.workspace_id
          }
        }
      },
      # Private: reachable only inside the VNet (APIM gets in through its VNet integration).
      [for n in(var.network == null ? [] : [var.network]) : {
        vnetConfiguration = { infrastructureSubnetId = n.cae_subnet_id, internal = true }
        zoneRedundant     = var.zone_redundant
      }]...
    )
  }
  sensitive_body = {
    properties = {
      appLogsConfiguration = {
        logAnalyticsConfiguration = { sharedKey = azurerm_log_analytics_workspace.platform.primary_shared_key }
      }
    }
  }
}

resource "azurerm_container_app" "agent" {
  name                         = var.names.app
  resource_group_name          = var.resource_group_name
  container_app_environment_id = azapi_resource.cae.id
  revision_mode                = "Single"
  workload_profile_name        = "Consumption"
  tags                         = var.tags

  identity {
    type         = "UserAssigned"
    identity_ids = [var.agent_identity.id]
  }

  # Read at runtime with the app's identity; the value never enters state or CI.
  secret {
    name                = "llm-api-key"
    key_vault_secret_id = var.llm_key_secret_id
    identity            = var.agent_identity.id
  }

  ingress {
    external_enabled = true
    target_port      = 8000
    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
    # No IP allowlist: APIM Consumption has no fixed IP. Easy Auth (gateway.tf) admits only the gateway.
    # With network set, "external" means visible inside the VNet only: the environment is internal.
  }

  template {
    min_replicas = var.replicas.min
    max_replicas = var.replicas.max

    container {
      name   = "agent"
      image  = var.image
      cpu    = 0.25
      memory = "0.5Gi"

      env {
        name        = "LLM_API_KEY"
        secret_name = "llm-api-key"
      }
      env {
        name  = "LLM_BASE_URL"
        value = var.llm_base_url
      }
      env {
        name  = "LLM_MODEL"
        value = var.llm_model
      }
      env {
        name  = "TICKETS_TABLE_ENDPOINT"
        value = var.tickets_table_endpoint
      }
      env {
        name  = "AZURE_CLIENT_ID" # tells DefaultAzureCredential which identity to use
        value = var.agent_identity.client_id
      }

      readiness_probe {
        transport = "HTTP"
        port      = 8000
        path      = "/healthz"
      }
    }
  }

  lifecycle {
    ignore_changes = [secret] # value comes from Key Vault, see the provider note
  }
}

# An internal environment has no public DNS: the VNet resolves its apps through this zone.
resource "azurerm_private_dns_zone" "cae" {
  count               = var.network == null ? 0 : 1
  name                = azapi_resource.cae.output.properties.defaultDomain
  resource_group_name = var.resource_group_name
  tags                = var.tags
}

resource "azurerm_private_dns_a_record" "cae" {
  count               = var.network == null ? 0 : 1
  name                = "*"
  private_dns_zone_id = azurerm_private_dns_zone.cae[0].id
  ttl                 = 300
  records             = [azapi_resource.cae.output.properties.staticIp]
}

resource "azurerm_private_dns_zone_virtual_network_link" "cae" {
  count               = var.network == null ? 0 : 1
  name                = "cae"
  private_dns_zone_id = azurerm_private_dns_zone.cae[0].id
  virtual_network_id  = var.network.vnet_id
}
