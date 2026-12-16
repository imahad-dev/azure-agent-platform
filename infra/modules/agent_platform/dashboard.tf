# Ops dashboard: an Azure Monitor workbook (free) over the JSON events the agent prints to stdout
# (see record() in services/agent/app/main.py). Container Apps ships stdout to this workspace.

locals {
  workspace_id = lower(azurerm_log_analytics_workspace.platform.id)

  # Every tile starts from the agent's events, parsed once.
  events = <<-KQL
    ContainerAppConsoleLogs_CL
    | where ContainerAppName_s == "${var.names.app}" and Log_s startswith "{\"event\""
    | extend e = parse_json(Log_s)
    | extend event = tostring(e.event), tenant = tostring(e.tenant), agent = tostring(e.agent),
             tokens = toint(e.tokens), latency_ms = toint(e.latency_ms), severity = tostring(e.severity)
  KQL

  tiles = [
    {
      title = "Calls, tokens and latency per tenant and agent"
      viz   = "table"
      query = "| where event == 'agent_call' | summarize calls = count(), tokens = sum(tokens), tokens_per_call = round(avg(tokens)), p50_ms = percentile(latency_ms, 50), p95_ms = percentile(latency_ms, 95) by tenant, agent | order by tokens desc"
    },
    {
      title = "Tokens per hour by tenant (what each tenant spends)"
      viz   = "timechart"
      query = "| where event == 'agent_call' | summarize tokens = sum(tokens) by tenant, bin(TimeGenerated, 1h)"
    },
    {
      title = "Latency p95 by agent"
      viz   = "timechart"
      query = "| where event == 'agent_call' | summarize p95_ms = percentile(latency_ms, 95) by agent, bin(TimeGenerated, 1h)"
    },
    {
      title = "Tickets drafted (by severity) and approved"
      viz   = "table"
      query = "| where event in ('ticket_drafted', 'ticket_approved') | summarize count() by tenant, event, severity"
    },
    {
      title = "Model provider errors"
      viz   = "timechart"
      query = "| where event == 'model_error' | summarize errors = count() by tenant, bin(TimeGenerated, 1h)"
    },
  ]
}

resource "azurerm_application_insights_workbook" "ops" {
  name                = uuidv5("url", "https://github.com/imahad-dev/azure-agent-platform/${var.names.app}/ops")
  resource_group_name = var.resource_group_name
  location            = var.location
  display_name        = "Agent platform: ops (${var.names.app})"
  source_id           = local.workspace_id
  tags                = var.tags

  data_json = jsonencode({
    version             = "Notebook/1.0"
    isLocked            = false
    fallbackResourceIds = [local.workspace_id]
    items = concat(
      [{
        type    = 1
        name    = "intro"
        content = { json = "Last 7 days. Each agent call logs its tenant, caller, tokens and latency (never the question or incident text)." }
      }],
      [for i, t in local.tiles : {
        type = 3
        name = "tile-${i}"
        content = {
          version                 = "KqlItem/1.0"
          title                   = t.title
          query                   = "${local.events}${t.query}"
          queryType               = 0
          resourceType            = "microsoft.operationalinsights/workspaces"
          crossComponentResources = [local.workspace_id]
          visualization           = t.viz
          timeContext             = { durationMs = 604800000 }
          size                    = 0
        }
      }],
    )
  })
}
