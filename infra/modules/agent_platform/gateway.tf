# Gateway: APIM in front of the agent. Student: Consumption ($0 fixed cost, pay per call past the free grant).
# Every call needs an Entra token with the Agent.Invoke role plus a subscription key. The key's product
# is the tenant: it sets the per-tenant rate limit and quota, and the X-Tenant header the app trusts.
# Consumption can't key limits on anything but the subscription (no rate-limit-by-key), so tenant = product.

locals {
  audience = "api://${var.api_client_id}"

  operations = {
    ask     = { method = "POST", url = "/runbook/ask" }
    triage  = { method = "POST", url = "/triage" }
    tickets = { method = "GET", url = "/tickets" }
    approve = { method = "POST", url = "/tickets/{ticket_id}/approve" }
  }
}

resource "azurerm_api_management" "gw" {
  name                = var.names.apim
  resource_group_name = var.resource_group_name
  location            = var.location
  publisher_name      = "azure-agent-platform"
  publisher_email     = "noreply@example.com" # required field; Consumption has no portal that mails it
  sku_name            = var.apim_sku
  tags                = var.tags

  # Outbound VNet integration (v2 SKUs): how the gateway reaches the internal environment.
  virtual_network_type = var.network == null ? "None" : "External"
  dynamic "virtual_network_configuration" {
    for_each = var.network == null ? [] : [var.network.apim_subnet_id]
    content {
      subnet_id = virtual_network_configuration.value
    }
  }

  identity {
    type         = "UserAssigned" # how the gateway proves itself to the app (Easy Auth below)
    identity_ids = [var.gateway_identity.id]
  }
}

resource "azurerm_api_management_api" "agent" {
  name                  = "agent"
  resource_group_name   = var.resource_group_name
  api_management_name   = azurerm_api_management.gw.name
  revision              = "1"
  display_name          = "Ops Copilot agent"
  path                  = "ops"
  protocols             = ["https"]
  service_url           = "https://${azurerm_container_app.agent.ingress[0].fqdn}"
  subscription_required = true
}

resource "azurerm_api_management_api_operation" "op" {
  for_each            = local.operations
  operation_id        = each.key
  api_name            = azurerm_api_management_api.agent.name
  api_management_name = azurerm_api_management.gw.name
  resource_group_name = var.resource_group_name
  display_name        = "${each.value.method} ${each.value.url}"
  method              = each.value.method
  url_template        = each.value.url

  dynamic "template_parameter" {
    for_each = each.key == "approve" ? ["ticket_id"] : []
    content {
      name     = template_parameter.value
      type     = "string"
      required = true
    }
  }
}

resource "azurerm_api_management_api_policy" "agent" {
  api_name            = azurerm_api_management_api.agent.name
  api_management_name = azurerm_api_management.gw.name
  resource_group_name = var.resource_group_name
  xml_content         = <<-XML
    <policies>
      <inbound>
        <base />
        <validate-azure-ad-token tenant-id="${var.tenant_id}" output-token-variable-name="jwt">
          <audiences><audience>${local.audience}</audience></audiences>
          <required-claims>
            <claim name="roles" match="any"><value>Agent.Invoke</value></claim>
          </required-claims>
        </validate-azure-ad-token>
        <!-- override: callers can't spoof who they are or which tenant they belong to -->
        <set-header name="X-Caller-Id" exists-action="override">
          <value>@(((Jwt)context.Variables["jwt"]).Claims.GetValueOrDefault("oid", ""))</value>
        </set-header>
        <set-header name="X-Tenant" exists-action="override">
          <value>@(context.Product.Id)</value>
        </set-header>
        <set-header name="Ocp-Apim-Subscription-Key" exists-action="delete" />
        <!-- replaces the caller's token: the app only accepts the gateway's identity -->
        <authentication-managed-identity resource="${local.audience}" client-id="${var.gateway_identity.client_id}" />
      </inbound>
      <backend><base /></backend>
      <outbound><base /></outbound>
      <on-error><base /></on-error>
    </policies>
  XML
}

# Approving needs a second role; checked before <base/> swaps the caller's token for the gateway's.
resource "azurerm_api_management_api_operation_policy" "approve" {
  api_name            = azurerm_api_management_api.agent.name
  api_management_name = azurerm_api_management.gw.name
  resource_group_name = var.resource_group_name
  operation_id        = azurerm_api_management_api_operation.op["approve"].operation_id
  xml_content         = <<-XML
    <policies>
      <inbound>
        <validate-azure-ad-token tenant-id="${var.tenant_id}" failed-validation-httpcode="403">
          <audiences><audience>${local.audience}</audience></audiences>
          <required-claims>
            <claim name="roles" match="any"><value>Tickets.Approve</value></claim>
          </required-claims>
        </validate-azure-ad-token>
        <base />
      </inbound>
      <backend><base /></backend>
      <outbound><base /></outbound>
      <on-error><base /></on-error>
    </policies>
  XML
}

resource "azurerm_api_management_product" "tenant" {
  for_each              = var.tenants
  product_id            = each.key
  display_name          = each.key
  api_management_name   = azurerm_api_management.gw.name
  resource_group_name   = var.resource_group_name
  subscription_required = true
  approval_required     = false
  published             = true
}

resource "azurerm_api_management_product_api" "tenant" {
  for_each            = var.tenants
  product_id          = azurerm_api_management_product.tenant[each.key].product_id
  api_name            = azurerm_api_management_api.agent.name
  api_management_name = azurerm_api_management.gw.name
  resource_group_name = var.resource_group_name
}

resource "azurerm_api_management_product_policy" "tenant" {
  for_each            = var.tenants
  product_id          = azurerm_api_management_product.tenant[each.key].product_id
  api_management_name = azurerm_api_management.gw.name
  resource_group_name = var.resource_group_name
  xml_content         = <<-XML
    <policies>
      <inbound>
        <base />
        <rate-limit calls="${each.value.calls_per_minute}" renewal-period="60" />
        <quota calls="${each.value.calls_per_month}" renewal-period="2592000" />
      </inbound>
      <backend><base /></backend>
      <outbound><base /></outbound>
      <on-error><base /></on-error>
    </policies>
  XML
}

resource "azurerm_api_management_subscription" "tenant" {
  for_each            = var.tenants
  display_name        = each.key
  product_id          = azurerm_api_management_product.tenant[each.key].id
  api_management_name = azurerm_api_management.gw.name
  resource_group_name = var.resource_group_name
  state               = "active"
  allow_tracing       = false # tracing exposes request internals to key holders
}

# Easy Auth on the app: only tokens issued to the gateway's identity get past, except /healthz.
resource "azapi_resource" "agent_auth" {
  type      = "Microsoft.App/containerApps/authConfigs@2026-07-01"
  name      = "current"
  parent_id = azurerm_container_app.agent.id

  body = {
    properties = {
      platform = { enabled = true }
      globalValidation = {
        unauthenticatedClientAction = "Return401"
        excludedPaths               = ["/healthz"]
      }
      identityProviders = {
        azureActiveDirectory = {
          enabled = true
          registration = {
            clientId     = var.api_client_id
            openIdIssuer = "https://sts.windows.net/${var.tenant_id}/v2.0"
          }
          validation = {
            allowedAudiences = [local.audience]
            defaultAuthorizationPolicy = {
              allowedPrincipals = { identities = [var.gateway_identity.principal_id] }
            }
          }
        }
      }
    }
  }
}
