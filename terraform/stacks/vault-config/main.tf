terraform {
  required_version = ">= 1.9.0"
  required_providers {
    vault = {
      source  = "hashicorp/vault"
      version = "~> 5.0"
    }
  }
  backend "http" {}
}

# VAULT_ADDR / VAULT_TOKEN come from the CI job (JWT login, ci-vault-admin role).
provider "vault" {}

module "vault_config" {
  source = "../../modules/vault-config"

  env                           = var.env
  kubernetes_api                = var.kubernetes_api
  kubernetes_ca_cert            = var.kubernetes_ca_cert
  postgres_rw_endpoint          = var.postgres_rw_endpoint
  postgres_vault_admin_password = var.postgres_vault_admin_password
  ingress_domains               = var.ingress_domains
}
