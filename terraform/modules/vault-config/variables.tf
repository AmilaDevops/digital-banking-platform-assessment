variable "env" {
  type = string
}

variable "kubernetes_api" {
  type = string
}

variable "kubernetes_ca_cert" {
  type = string
}

variable "postgres_rw_endpoint" {
  description = "host:port of the HAProxy RW endpoint, e.g. pg-rw.prod.dbp.bank.local:5000"
  type        = string
}

variable "postgres_vault_admin_password" {
  description = "Initial password; Vault rotates it immediately (rotate-root) after the first apply."
  type        = string
  sensitive   = true
}

variable "ingress_domains" {
  type = list(string)
}
