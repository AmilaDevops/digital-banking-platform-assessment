terraform {
  required_version = ">= 1.9.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.10"
    }
  }

  # Same GitLab-managed state backend as the on-prem stack, separate state
  # file per env so a DR change can never plan against on-prem resources.
  backend "http" {}
}

provider "azurerm" {
  features {
    key_vault {
      purge_soft_delete_on_destroy = false
    }
    resource_group {
      prevent_deletion_if_contains_resources = true
    }
  }
  # Auth: workload identity federation from the GitLab runner (ARM_USE_OIDC=true,
  # ARM_CLIENT_ID / ARM_TENANT_ID / ARM_SUBSCRIPTION_ID from CI variables).
  # No client secrets stored anywhere.
}
