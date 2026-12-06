variable "subscription_id" {
  type        = string
  description = "Azure for Students subscription id (az account show --query id -o tsv)."
}

variable "location" {
  type        = string
  description = "One of the regions your subscription allows (scripts/find-allowed-regions.ps1)."
}

variable "alert_email" {
  type        = string
  sensitive   = true
  description = "Where budget alerts go. Kept in terraform.tfvars, which is gitignored."
}

variable "budget_amount" {
  type        = number
  default     = 5
  description = "Monthly budget in USD. Alerts at 50% actual and 100% forecast."
}

variable "github_repo" {
  type        = string
  default     = "imahad-dev@234563281/azure-agent-platform@1486243609"
  description = "Repo as it appears in GitHub's OIDC subject claim: owner@ownerId/name@repoId (new repos use immutable IDs, so a recreated repo with the same name can't log in). IDs: gh api repos/OWNER/NAME --jq '.owner.id, .id'."
}

variable "oidc_issuer" {
  type        = string
  default     = "https://token.actions.githubusercontent.com"
  description = "OIDC issuer of the CI system."
}

variable "ci_subjects" {
  type        = list(string)
  default     = []
  description = "Override federated credential subjects (e.g. for Azure DevOps). Empty = GitHub main + pull_request."
}

variable "extra_allowed_resource_types" {
  type        = list(string)
  default     = []
  description = "Temporarily allow more types, e.g. [\"Microsoft.ContainerService/managedClusters\"] for the short AKS demo."
}
