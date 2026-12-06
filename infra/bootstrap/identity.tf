# CI identity: a user-assigned managed identity with federated credentials.
# No app registration (often blocked in university tenants) and no secrets:
# the pipeline swaps its OIDC token for an Azure token.
# Defaults target GitHub Actions; for Azure DevOps set oidc_issuer and ci_subjects
# to the values the ADO service connection shows.

resource "azurerm_user_assigned_identity" "ci" {
  name                = "id-aap-ci"
  resource_group_name = azurerm_resource_group.tfstate.name
  location            = var.location
  tags                = local.tags
}

locals {
  ci_subjects = length(var.ci_subjects) > 0 ? var.ci_subjects : [
    "repo:${var.github_repo}:ref:refs/heads/main",
    "repo:${var.github_repo}:pull_request",
  ]
}

resource "azurerm_federated_identity_credential" "ci" {
  for_each                  = { for i, s in local.ci_subjects : "ci-${i}" => s }
  name                      = each.key
  user_assigned_identity_id = azurerm_user_assigned_identity.ci.id
  audience                  = ["api://AzureADTokenExchange"]
  issuer                    = var.oidc_issuer
  subject                   = each.value
}

# Least privilege: deploy into the student RG only; read the rest so the
# enterprise env can be planned (never applied); read/write state blobs.
resource "azurerm_role_assignment" "ci_platform" {
  scope                = azurerm_resource_group.platform.id
  role_definition_name = "Contributor"
  principal_id         = azurerm_user_assigned_identity.ci.principal_id
}

resource "azurerm_role_assignment" "ci_reader" {
  scope                = data.azurerm_subscription.current.id
  role_definition_name = "Reader"
  principal_id         = azurerm_user_assigned_identity.ci.principal_id
}

resource "azurerm_role_assignment" "ci_state" {
  scope                = azurerm_storage_account.tfstate.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.ci.principal_id
}
