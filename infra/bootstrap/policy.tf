# Policy guard on the student resource group: Azure itself refuses anything
# that isn't on the free/cheap list, so a typo can't cost money.
# Built-ins are looked up by display name, so no hard-coded GUIDs.

data "azurerm_policy_definition" "allowed_locations" {
  display_name = "Allowed locations"
}

data "azurerm_policy_definition" "allowed_types" {
  display_name = "Allowed resource types"
}

data "azurerm_policy_definition" "storage_skus" {
  display_name = "Storage accounts should be limited by allowed SKUs"
}

resource "azurerm_resource_group_policy_assignment" "locations" {
  name                 = "aap-allowed-locations"
  resource_group_id    = azurerm_resource_group.platform.id
  policy_definition_id = data.azurerm_policy_definition.allowed_locations.id
  parameters = jsonencode({
    listOfAllowedLocations = { value = [var.location] }
  })
}

resource "azurerm_resource_group_policy_assignment" "types" {
  name                 = "aap-allowed-resource-types"
  resource_group_id    = azurerm_resource_group.platform.id
  policy_definition_id = data.azurerm_policy_definition.allowed_types.id
  parameters = jsonencode({
    # shortcut: covers the M1-M3 stack only; add types here (or via extra_allowed_resource_types) as milestones need them
    listOfResourceTypesAllowed = { value = concat([
      "Microsoft.App/managedEnvironments",
      "Microsoft.App/containerApps",
      "Microsoft.App/jobs",
      "Microsoft.ApiManagement/service",
      "Microsoft.KeyVault/vaults",
      "Microsoft.Storage/storageAccounts",
      "Microsoft.ManagedIdentity/userAssignedIdentities",
      "Microsoft.OperationalInsights/workspaces",
      "Microsoft.Insights/components",
      "Microsoft.Insights/actionGroups",
      "Microsoft.Insights/metricAlerts",
      "Microsoft.Insights/scheduledQueryRules",
      "Microsoft.Insights/workbooks",                       # M6 ops dashboard
      "Microsoft.AlertsManagement/smartDetectorAlertRules", # App Insights creates this automatically
    ], var.extra_allowed_resource_types) }
  })
}

resource "azurerm_resource_group_policy_assignment" "storage_skus" {
  name                 = "aap-storage-lrs-only"
  resource_group_id    = azurerm_resource_group.platform.id
  policy_definition_id = data.azurerm_policy_definition.storage_skus.id
  parameters = jsonencode({
    listOfAllowedSKUs = { value = ["Standard_LRS"] }
  })
}

# Custom policy: API Management must stay on the Consumption tier
# (Developer/Standard tiers bill per hour even when idle).
resource "azurerm_policy_definition" "apim_consumption_only" {
  name         = "aap-apim-consumption-only"
  display_name = "AAP: API Management must use the Consumption SKU"
  policy_type  = "Custom"
  mode         = "Indexed"

  policy_rule = jsonencode({
    if = {
      allOf = [
        { field = "type", equals = "Microsoft.ApiManagement/service" },
        { field = "Microsoft.ApiManagement/service/sku.name", notEquals = "Consumption" },
      ]
    }
    then = { effect = "deny" }
  })
}

resource "azurerm_resource_group_policy_assignment" "apim_consumption_only" {
  name                 = "aap-apim-consumption-only"
  resource_group_id    = azurerm_resource_group.platform.id
  policy_definition_id = azurerm_policy_definition.apim_consumption_only.id
}
