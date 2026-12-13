# Bootstrap: run once by a human (Owner on the subscription).
# Creates the remote Terraform state store, the cost guard (budget alert),
# the policy guard (policy.tf) and the CI identity (identity.tf).
# Local state on purpose: this stack creates the store everything else uses.

terraform {
  required_version = ">= 1.9"
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.0"
    }
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 3.10"
    }
  }
}

provider "azurerm" {
  features {}
  subscription_id     = var.subscription_id
  storage_use_azuread = true # state account has shared keys disabled

  # azurerm 5 registers nothing by default, and CI (RG-scoped Contributor) can't
  # register at subscription scope, so the Owner-run bootstrap registers what the
  # platform uses. Keep in step with the allowed resource types in policy.tf.
  resource_providers_to_register = [
    "Microsoft.ManagedIdentity",
    "Microsoft.Storage",
    "Microsoft.App",
    "Microsoft.ApiManagement",
    "Microsoft.KeyVault",
    "Microsoft.OperationalInsights",
    "Microsoft.Insights",
    "Microsoft.AlertsManagement",
  ]
}

data "azurerm_subscription" "current" {}
data "azurerm_client_config" "current" {}

locals {
  suffix = substr(sha1(var.subscription_id), 0, 6) # stable name suffix, no random provider needed
  tags = {
    project    = "azure-agent-platform"
    env        = "student"
    managed_by = "terraform"
  }
}

# ---------- Resource groups ----------
resource "azurerm_resource_group" "tfstate" {
  name     = "rg-aap-tfstate"
  location = var.location
  tags     = local.tags
}

resource "azurerm_resource_group" "platform" {
  name     = "rg-aap-student"
  location = var.location
  tags     = local.tags
}

# ---------- Remote state (Entra auth only, no access keys) ----------
resource "azurerm_storage_account" "tfstate" {
  name                            = "staaptf${local.suffix}"
  resource_group_name             = azurerm_resource_group.tfstate.name
  location                        = var.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  min_tls_version                 = "TLS1_2"
  shared_access_key_enabled       = false
  allow_nested_items_to_be_public = false
  tags                            = local.tags

  blob_properties {
    versioning_enabled = true
    delete_retention_policy {
      days = 7
    }
  }
}

resource "azurerm_storage_container" "tfstate" {
  name                  = "tfstate"
  storage_account_id    = azurerm_storage_account.tfstate.id
  container_access_type = "private"
}

resource "azurerm_role_assignment" "me_state" {
  scope                = azurerm_storage_account.tfstate.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = data.azurerm_client_config.current.object_id
}

# ---------- Cost guard ----------
resource "azurerm_consumption_budget_subscription" "guard" {
  name            = "budget-aap-guard"
  subscription_id = data.azurerm_subscription.current.id
  amount          = var.budget_amount
  time_grain      = "Monthly"

  time_period {
    start_date = formatdate("YYYY-MM-01'T'00:00:00Z", plantimestamp())
  }

  notification {
    threshold      = 50
    operator       = "GreaterThan"
    threshold_type = "Actual"
    contact_emails = [var.alert_email]
  }

  notification {
    threshold      = 100
    operator       = "GreaterThan"
    threshold_type = "Forecasted"
    contact_emails = [var.alert_email]
  }

  lifecycle {
    ignore_changes = [time_period] # start date is fixed at creation
  }
}
