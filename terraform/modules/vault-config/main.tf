# Vault configuration as code: secret engines, auth methods, roles, policies.
# Applied by the pipeline after Vault is initialised (init itself is a manual,
# witnessed ceremony - recovery keys never touch CI).

locals {
  k8s_mount = "kubernetes-dbp-${var.env}"
}

# --- audit -----------------------------------------------------------------
resource "vault_audit" "file" {
  type    = "file"
  options = {
    file_path = "/var/log/vault/audit.log"
    mode      = "0600"
  }
}

# --- KV for static secrets -------------------------------------------------
resource "vault_mount" "kv" {
  path        = "kv-dbp-${var.env}"
  type        = "kv"
  options     = { version = "2" }
  description = "Static secrets for the digital banking platform (${var.env})"
}

resource "vault_kv_secret_backend_v2" "kv" {
  mount                = vault_mount.kv.path
  max_versions         = 10
  delete_version_after = 0
}

# --- Kubernetes auth (one mount per cluster) -------------------------------
resource "vault_auth_backend" "k8s" {
  type = "kubernetes"
  path = local.k8s_mount
}

resource "vault_kubernetes_auth_backend_config" "k8s" {
  backend            = vault_auth_backend.k8s.path
  kubernetes_host    = var.kubernetes_api
  kubernetes_ca_cert = var.kubernetes_ca_cert
  # Vault uses the client's own JWT for TokenReview, so no long-lived
  # reviewer token is stored here.
  disable_local_ca_jwt = true
}

resource "vault_kubernetes_auth_backend_role" "role" {
  for_each = {
    external-secrets = { sa = ["external-secrets"], ns = ["external-secrets"], policies = ["eso-kv-read"] }
    cert-manager     = { sa = ["cert-manager-vault"], ns = ["cert-manager"], policies = ["pki-k8s-ingress"] }
    accounts-app     = { sa = ["accounts-service-eso"], ns = ["accounts"], policies = ["db-accounts"] }
    payments-app     = { sa = ["payments-service-eso"], ns = ["payments"], policies = ["db-payments"] }
  }

  backend                          = vault_auth_backend.k8s.path
  role_name                        = each.key
  bound_service_account_names      = each.value.sa
  bound_service_account_namespaces = each.value.ns
  token_policies                   = each.value.policies
  token_ttl                        = 900
  token_max_ttl                    = 3600
  audience                         = "vault"
}

# --- Dynamic Postgres credentials ------------------------------------------
resource "vault_database_secrets_mount" "db" {
  path = "database"

  postgresql {
    name                     = "dbp-${var.env}"
    connection_url           = "postgresql://{{username}}:{{password}}@${var.postgres_rw_endpoint}/postgres?sslmode=verify-full"
    username                 = "vault_admin"
    password                 = var.postgres_vault_admin_password
    verify_connection        = true
    allowed_roles            = ["accounts-app", "payments-app"]
    password_authentication  = "scram-sha-256"
    root_rotation_statements = [
      "ALTER ROLE \"{{name}}\" WITH PASSWORD '{{password}}';",
    ]
  }
}

resource "vault_database_secret_backend_role" "app" {
  for_each = {
    accounts-app = "accounts_app"
    payments-app = "payments_app"
  }

  name    = each.key
  backend = vault_database_secrets_mount.db.path
  db_name = vault_database_secrets_mount.db.postgresql[0].name
  # Users inherit privileges from the NOLOGIN group role created by Ansible.
  creation_statements = [
    "CREATE ROLE \"{{name}}\" WITH LOGIN PASSWORD '{{password}}' VALID UNTIL '{{expiration}}' IN ROLE ${each.value};",
  ]
  revocation_statements = [
    "REASSIGN OWNED BY \"{{name}}\" TO ${each.value};",
    "DROP OWNED BY \"{{name}}\";",
    "DROP ROLE IF EXISTS \"{{name}}\";",
  ]
  default_ttl = 86400  # 24h; ESO refreshes every 12h
  max_ttl     = 172800
}

# --- PKI (intermediate, signed offline by the bank root CA) ----------------
resource "vault_mount" "pki_int" {
  path                  = "pki-int-dbp-${var.env}"
  type                  = "pki"
  max_lease_ttl_seconds = 63072000
}

resource "vault_pki_secret_backend_role" "server" {
  backend            = vault_mount.pki_int.path
  name               = "server"
  allowed_domains    = ["${var.env}.dbp.bank.local", "dbp.bank.local"]
  allow_subdomains   = true
  allow_bare_domains = true
  allow_ip_sans      = true
  key_type           = "ec"
  key_bits           = 256
  max_ttl            = "2160h"
  ttl                = "720h"
  server_flag        = true
  client_flag        = true # etcd/patroni use mutual TLS
}

resource "vault_pki_secret_backend_role" "k8s_ingress" {
  backend          = vault_mount.pki_int.path
  name             = "k8s-ingress"
  allowed_domains  = var.ingress_domains
  allow_subdomains = true
  key_type         = "ec"
  key_bits         = 256
  max_ttl          = "2160h"
  server_flag      = true
  client_flag      = false
}

# --- Transit key for cosign (image signing; key is never exportable) -------
resource "vault_mount" "transit" {
  path = "transit"
  type = "transit"
}

resource "vault_transit_secret_backend_key" "cosign" {
  backend          = vault_mount.transit.path
  name             = "cosign-dbp"
  type             = "ecdsa-p256"
  exportable       = false
  deletion_allowed = false
}

# --- GitLab CI (JWT/OIDC) --------------------------------------------------
# Pipelines authenticate with the job's ID token. Roles are bound to the
# project path AND to protected refs, so a feature-branch job can't sign
# images or read prod secrets.
resource "vault_jwt_auth_backend" "gitlab" {
  path               = "jwt-gitlab"
  type               = "jwt"
  oidc_discovery_url = "https://gitlab.bank.local"
  bound_issuer       = "https://gitlab.bank.local"
}

resource "vault_jwt_auth_backend_role" "ci" {
  for_each = {
    ci-sign      = { policies = ["ci-cosign-sign"], protected = true }
    ci-ansible   = { policies = ["ci-ansible-${var.env}"], protected = true }
    ci-terraform = { policies = ["ci-terraform-${var.env}"], protected = true }
  }

  backend           = vault_jwt_auth_backend.gitlab.path
  role_name         = "${each.key}-${var.env}"
  role_type         = "jwt"
  user_claim        = "user_email"
  bound_audiences   = ["https://vault.dbp.bank.local"]
  bound_claims_type = "glob"
  bound_claims      = {
    project_path  = "platform/bfsi-platform"
    ref_protected = tostring(each.value.protected)
    environment   = var.env == "prod" ? "production*" : "*"
  }
  token_policies = each.value.policies
  token_ttl      = 900
  token_max_ttl  = 3600
}

# --- policies --------------------------------------------------------------
resource "vault_policy" "this" {
  for_each = fileset("${path.module}/policies", "*.hcl")

  name   = replace(trimsuffix(each.value, ".hcl"), "ENV", var.env)
  policy = replace(file("${path.module}/policies/${each.value}"), "ENV", var.env)
}
