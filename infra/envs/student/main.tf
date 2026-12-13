# Student env: the agent on Container Apps (Consumption, scales to zero).
# Applied by CI on every push to main. Target: $0/month inside the free grants.
# The platform itself is infra/modules/agent_platform; this root feeds it bootstrap-made pieces.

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
  rg     = "rg-aap-student"
  suffix = substr(sha1(var.subscription_id), 0, 6) # same suffix bootstrap uses
  tags = {
    project    = "azure-agent-platform"
    env        = "student"
    managed_by = "terraform"
  }
}

data "azurerm_client_config" "current" {}

data "azurerm_resource_group" "platform" {
  name = local.rg
}

# Created by bootstrap (needs Owner to grant roles, and Entra rights for the gateway's API role)
data "azurerm_user_assigned_identity" "agent" {
  name                = "id-aap-agent"
  resource_group_name = local.rg
}

data "azurerm_user_assigned_identity" "gateway" {
  name                = "id-aap-gateway"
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

module "platform" {
  source = "../../modules/agent_platform"

  resource_group_name = local.rg
  resource_group_id   = data.azurerm_resource_group.platform.id
  location            = data.azurerm_resource_group.platform.location
  tags                = local.tags
  names = {
    log  = "log-aap-student"
    cae  = "cae-aap-student"
    app  = "ca-aap-agent"
    apim = "apim-aap-${local.suffix}"
  }

  agent_identity = {
    id        = data.azurerm_user_assigned_identity.agent.id
    client_id = data.azurerm_user_assigned_identity.agent.client_id
  }
  gateway_identity = {
    id           = data.azurerm_user_assigned_identity.gateway.id
    client_id    = data.azurerm_user_assigned_identity.gateway.client_id
    principal_id = data.azurerm_user_assigned_identity.gateway.principal_id
  }
  llm_key_secret_id      = "${data.azurerm_key_vault.platform.vault_uri}secrets/llm-api-key"
  tickets_table_endpoint = data.azurerm_storage_account.data.primary_table_endpoint
  api_client_id          = var.api_client_id
  tenant_id              = data.azurerm_client_config.current.tenant_id

  image        = var.image
  llm_base_url = var.llm_base_url
  llm_model    = var.llm_model

  # shortcut: two demo tenants with the same limits; give each its own numbers when there are real ones
  tenants = {
    tenant-a = { calls_per_minute = 10, calls_per_month = 1000 }
    tenant-b = { calls_per_minute = 10, calls_per_month = 1000 }
  }
}

# M4 refactor: the resources moved into the module; these keep their state instead of replacing them.
moved {
  from = azurerm_log_analytics_workspace.platform
  to   = module.platform.azurerm_log_analytics_workspace.platform
}

moved {
  from = azapi_resource.cae
  to   = module.platform.azapi_resource.cae
}

moved {
  from = azurerm_container_app.agent
  to   = module.platform.azurerm_container_app.agent
}

moved {
  from = azapi_resource.agent_auth
  to   = module.platform.azapi_resource.agent_auth
}

moved {
  from = azurerm_api_management.gw
  to   = module.platform.azurerm_api_management.gw
}

moved {
  from = azurerm_api_management_api.agent
  to   = module.platform.azurerm_api_management_api.agent
}

moved {
  from = azurerm_api_management_api_operation.op
  to   = module.platform.azurerm_api_management_api_operation.op
}

moved {
  from = azurerm_api_management_api_operation_policy.approve
  to   = module.platform.azurerm_api_management_api_operation_policy.approve
}

moved {
  from = azurerm_api_management_api_policy.agent
  to   = module.platform.azurerm_api_management_api_policy.agent
}

moved {
  from = azurerm_api_management_product.tenant
  to   = module.platform.azurerm_api_management_product.tenant
}

moved {
  from = azurerm_api_management_product_api.tenant
  to   = module.platform.azurerm_api_management_product_api.tenant
}

moved {
  from = azurerm_api_management_product_policy.tenant
  to   = module.platform.azurerm_api_management_product_policy.tenant
}

moved {
  from = azurerm_api_management_subscription.tenant
  to   = module.platform.azurerm_api_management_subscription.tenant
}
