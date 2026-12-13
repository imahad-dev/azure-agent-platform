variable "subscription_id" {
  type = string
}

variable "location" {
  type    = string
  default = "southeastasia"
}

variable "image" {
  type        = string
  description = "Same image student runs: ghcr.io/<owner>/azure-agent-platform:<git sha>."
}

variable "api_client_id" {
  type        = string
  description = "Bootstrap output api_client_id (the tenant's shared Entra API)."
}

variable "api_sp_object_id" {
  type        = string
  description = "Object id of that API's service principal (bootstrap output api_sp_object_id), to grant the gateway its role."
}

variable "openai_model" {
  type = object({ name = string, version = string, capacity_k_tpm = number })
  default = {
    name           = "gpt-4.1-mini"
    version        = "2025-04-14"
    capacity_k_tpm = 50
  }
}

variable "tenants" {
  type = map(object({ calls_per_minute = number, calls_per_month = number }))
  default = {
    tenant-a = { calls_per_minute = 600, calls_per_month = 1000000 }
    tenant-b = { calls_per_minute = 300, calls_per_month = 500000 }
  }
}
