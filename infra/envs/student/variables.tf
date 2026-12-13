variable "subscription_id" {
  type = string
}

variable "key_vault_name" {
  type        = string
  description = "Bootstrap output key_vault_name."
}

variable "image" {
  type        = string
  description = "Agent image, e.g. ghcr.io/<owner>/azure-agent-platform:<git sha>. CI sets it."
}

variable "api_client_id" {
  type        = string
  description = "Bootstrap output api_client_id: the Entra API the gateway and Easy Auth check tokens against."
}

variable "llm_base_url" {
  type    = string
  default = "https://api.groq.com/openai/v1"
}

variable "llm_model" {
  type    = string
  default = "openai/gpt-oss-120b"
}
