variable "subscription_id" {
  type = string
}

variable "key_vault_name" {
  type        = string
  description = "Bootstrap output key_vault_name."
}

variable "image" {
  type        = string
  description = "Agent image, e.g. ghcr.io/<owner>/azure-agent-platform/agent:<git sha>. CI sets it."
}

variable "allowed_ip_ranges" {
  type        = list(string)
  description = "CIDRs allowed to call the agent until M3 adds auth, e.g. [\"203.0.113.7/32\"]."
  validation {
    condition     = length(var.allowed_ip_ranges) > 0 && alltrue([for c in var.allowed_ip_ranges : can(cidrhost(c, 0))])
    error_message = "Give at least one CIDR: with none, ingress would be open to the internet."
  }
}

variable "llm_base_url" {
  type    = string
  default = "https://api.groq.com/openai/v1"
}

variable "llm_model" {
  type    = string
  default = "openai/gpt-oss-120b"
}
