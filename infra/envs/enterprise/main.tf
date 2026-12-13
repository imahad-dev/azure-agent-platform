# Enterprise env: the same platform module with every production flag on.
# NEVER APPLIED (ADR 0001): CI runs validate, plan, checkov and infracost to prove it is correct,
# secure and costed. Unlike student, it builds its own foundation (network, vault, storage, model)
# instead of borrowing bootstrap's, so the plan shows the whole production footprint.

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
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 3.10"
    }
  }
  backend "azurerm" {
    resource_group_name = "rg-aap-tfstate"
    container_name      = "tfstate"
    key                 = "enterprise.tfstate"
    use_azuread_auth    = true
  }
}

provider "azurerm" {
  features {}
  subscription_id                = var.subscription_id
  storage_use_azuread            = true
  resource_providers_to_register = []
}

provider "azapi" {
  subscription_id = var.subscription_id
}

provider "azuread" {}

locals {
  suffix = substr(sha1(var.subscription_id), 0, 6)
  tags = {
    project    = "azure-agent-platform"
    env        = "enterprise"
    managed_by = "terraform"
  }
  agent_invoke_role_id = "9b46482b-c635-495f-8b8f-3eb97e07a45a" # Agent.Invoke, fixed in bootstrap/governance.tf
}

data "azurerm_client_config" "current" {}

resource "azurerm_resource_group" "platform" {
  name     = "rg-aap-enterprise"
  location = var.location
  tags     = local.tags
}

# ---------- Identities ----------
resource "azurerm_user_assigned_identity" "agent" {
  name                = "id-aap-agent"
  resource_group_name = azurerm_resource_group.platform.name
  location            = var.location
  tags                = local.tags
}

resource "azurerm_user_assigned_identity" "gateway" {
  name                = "id-aap-gateway"
  resource_group_name = azurerm_resource_group.platform.name
  location            = var.location
  tags                = local.tags
}

# The tenant's Entra API is shared with student (bootstrap owns it); the gateway needs a role on it.
resource "azuread_app_role_assignment" "gateway" {
  app_role_id         = local.agent_invoke_role_id
  principal_object_id = azurerm_user_assigned_identity.gateway.principal_id
  resource_object_id  = var.api_sp_object_id
}

# ---------- The platform: same module as student, production flags on ----------
module "platform" {
  source = "../../modules/agent_platform"

  resource_group_name = azurerm_resource_group.platform.name
  resource_group_id   = azurerm_resource_group.platform.id
  location            = var.location
  tags                = local.tags
  names = {
    log  = "log-aap-enterprise"
    cae  = "cae-aap-enterprise"
    app  = "ca-aap-agent"
    apim = "apim-aap-ent-${local.suffix}"
  }

  agent_identity = {
    id        = azurerm_user_assigned_identity.agent.id
    client_id = azurerm_user_assigned_identity.agent.client_id
  }
  gateway_identity = {
    id           = azurerm_user_assigned_identity.gateway.id
    client_id    = azurerm_user_assigned_identity.gateway.client_id
    principal_id = azurerm_user_assigned_identity.gateway.principal_id
  }
  # Value set once by an operator after deploy, as in student: it never enters state or CI.
  llm_key_secret_id      = "${azurerm_key_vault.platform.vault_uri}secrets/llm-api-key"
  tickets_table_endpoint = azurerm_storage_account.data.primary_table_endpoint
  api_client_id          = var.api_client_id
  tenant_id              = data.azurerm_client_config.current.tenant_id

  image        = var.image
  llm_base_url = "https://${azurerm_cognitive_account.openai.custom_subdomain_name}.openai.azure.com/openai/v1/"
  llm_model    = azurerm_cognitive_deployment.chat.name

  tenants = var.tenants

  apim_sku = "StandardV2_1"
  network = {
    vnet_id        = azurerm_virtual_network.platform.id
    cae_subnet_id  = azurerm_subnet.cae.id
    apim_subnet_id = azurerm_subnet.apim.id
  }
  zone_redundant     = true
  replicas           = { min = 2, max = 10 } # warm and spread over zones; no cold starts
  log_daily_quota_gb = -1
  log_retention_days = 90
}
