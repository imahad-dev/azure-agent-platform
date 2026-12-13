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
