# Everything env-specific comes in here, so student (bootstrap-made identities and vault)
# and enterprise (creates its own) share one definition of the platform.

variable "resource_group_name" {
  type = string
}

variable "resource_group_id" {
  type = string
}

variable "location" {
  type = string
}

variable "tags" {
  type = map(string)
}

variable "names" {
  type = object({
    log  = string
    cae  = string
    app  = string
    apim = string # globally unique
  })
}

variable "agent_identity" {
  description = "User-assigned identity the app runs as: reads the LLM key and the ticket table."
  type        = object({ id = string, client_id = string })
}

variable "gateway_identity" {
  description = "User-assigned identity APIM calls the app with. Must hold a role on the API (see bootstrap)."
  type        = object({ id = string, client_id = string, principal_id = string })
}

variable "llm_key_secret_id" {
  description = "Key Vault secret URL of the LLM API key, read at runtime by the app's identity."
  type        = string
}

variable "tickets_table_endpoint" {
  type = string
}

variable "api_client_id" {
  description = "Client id of the Entra API the gateway and Easy Auth check tokens against."
  type        = string
}

variable "tenant_id" {
  type = string
}

variable "image" {
  type = string
}

variable "llm_base_url" {
  type = string
}

variable "llm_model" {
  type = string
}

variable "tenants" {
  description = "One APIM product per tenant, with its own limits."
  type        = map(object({ calls_per_minute = number, calls_per_month = number }))
}

# ---------- Feature flags (ADR 0001). Defaults are the student values: $0/month. ----------

variable "apim_sku" {
  description = "Consumption_0 (student, pay per call) or e.g. StandardV2_1 (enterprise: VNet integration, SLA)."
  type        = string
  default     = "Consumption_0"
}

variable "network" {
  description = <<-EOT
    null = public endpoints (student). Set = private networking: the Container Apps environment is
    internal to the VNet and APIM reaches it through VNet integration. APIM needs a StandardV2+ SKU.
  EOT
  type = object({
    vnet_id        = string
    cae_subnet_id  = string # /27 or larger, delegated to Microsoft.App/environments
    apim_subnet_id = string # delegated to Microsoft.Web/serverFarms
  })
  default = null
  validation {
    condition     = var.network == null || !startswith(var.apim_sku, "Consumption")
    error_message = "APIM Consumption can't join a VNet: use a StandardV2 or PremiumV2 SKU with network."
  }
}

variable "zone_redundant" {
  description = "Spread the Container Apps environment over availability zones. Needs network."
  type        = bool
  default     = false
  validation {
    condition     = !var.zone_redundant || var.network != null
    error_message = "Zone redundancy needs a VNet-integrated environment: set network too."
  }
}

variable "replicas" {
  description = "min 0 scales to zero (student); production keeps warm replicas."
  type        = object({ min = number, max = number })
  default     = { min = 0, max = 1 }
}

variable "log_daily_quota_gb" {
  description = "Log Analytics ingestion cap; 0.1 keeps student inside the free 5 GB/month, -1 = no cap."
  type        = number
  default     = 0.1
}

variable "log_retention_days" {
  type    = number
  default = 30
}
