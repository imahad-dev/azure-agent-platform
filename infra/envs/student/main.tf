# Student env: the agent on Container Apps (Consumption, scales to zero).
# Applied by CI on every push to main. Target: $0/month inside the free grants.
# shortcut: flat resources, no modules yet; M4 extracts modules with feature flags (ADR 0001).

terraform {
  required_version = ">= 1.9"
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.0"
    }
    azapi = {
      source  = "Azure/azapi"
      version = "~> 2.14"
    }
  }
  # storage_account_name comes from -backend-config (bootstrap output backend_config)
  backend "azurerm" {
    resource_group_name = "rg-aap-tfstate"
    container_name      = "tfstate"
    key                 = "student.tfstate"
    use_azuread_auth    = true
  }
}

provider "azurerm" {
  features {}
  subscription_id                = var.subscription_id
  storage_use_azuread            = true
  resource_providers_to_register = [] # bootstrap registered them; CI can't
}

provider "azapi" {
  subscription_id = var.subscription_id
}

locals {
  rg = "rg-aap-student"
  tags = {
    project    = "azure-agent-platform"
    env        = "student"
    managed_by = "terraform"
  }
}

data "azurerm_resource_group" "platform" {
  name = local.rg
}

# Created by bootstrap (needs Owner to grant roles)
data "azurerm_user_assigned_identity" "agent" {
  name                = "id-aap-agent"
  resource_group_name = local.rg
}

data "azurerm_key_vault" "platform" {
  name                = var.key_vault_name
  resource_group_name = local.rg
}

data "azurerm_storage_account" "data" {
  name                = "staapdata${local.suffix}"
  resource_group_name = local.rg
}

resource "azurerm_log_analytics_workspace" "platform" {
  name                = "log-aap-student"
  resource_group_name = local.rg
  location            = data.azurerm_resource_group.platform.location
  sku                 = "PerGB2018"
  retention_in_days   = 30
  daily_quota_gb      = 0.1 # ~3 GB/month, inside the 5 GB free allowance
  tags                = local.tags
}

# azapi, not azurerm: Azure now creates environments in "Express" mode unless
# environmentMode is set, and Express can't use Key Vault secret references.
# azurerm 5.x has no argument for the mode. Consumption profile: scale to zero, no fixed fee.
resource "azapi_resource" "cae" {
  type      = "Microsoft.App/managedEnvironments@2026-07-01"
  name      = "cae-aap-student"
  parent_id = data.azurerm_resource_group.platform.id
  location  = data.azurerm_resource_group.platform.location
  tags      = local.tags

  body = {
    properties = {
      environmentMode  = "WorkloadProfiles"
      workloadProfiles = [{ name = "Consumption", workloadProfileType = "Consumption" }]
      appLogsConfiguration = {
        destination = "log-analytics"
        logAnalyticsConfiguration = {
          customerId = azurerm_log_analytics_workspace.platform.workspace_id
        }
      }
    }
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
  name                         = "ca-aap-agent"
  resource_group_name          = local.rg
  container_app_environment_id = azapi_resource.cae.id
  revision_mode                = "Single"
  tags                         = local.tags

  identity {
    type         = "UserAssigned"
    identity_ids = [data.azurerm_user_assigned_identity.agent.id]
  }

  # Read at runtime with the app's identity; the value never enters state or CI.
  secret {
    name                = "llm-api-key"
    key_vault_secret_id = "${data.azurerm_key_vault.platform.vault_uri}secrets/llm-api-key"
    identity            = data.azurerm_user_assigned_identity.agent.id
  }

  ingress {
    external_enabled = true
    target_port      = 8000
    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
    # No IP allowlist: APIM Consumption has no fixed IP. Easy Auth (gateway.tf) admits only the gateway.
  }

  template {
    min_replicas = 0 # scale to zero: no requests, no cost
    max_replicas = 1 # cost cap; tickets live in Table Storage, so raising it is safe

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
        value = data.azurerm_storage_account.data.primary_table_endpoint
      }
      env {
        name  = "AZURE_CLIENT_ID" # tells DefaultAzureCredential which identity to use
        value = data.azurerm_user_assigned_identity.agent.client_id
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
