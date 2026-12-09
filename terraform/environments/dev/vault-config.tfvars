env                  = "dev"
kubernetes_api       = "https://10.30.20.5:6443"
kubernetes_ca_cert   = "REPLACE-WITH-CLUSTER-CA-PEM"
postgres_rw_endpoint = "pg-rw.dev.dbp.bank.local:5432"
ingress_domains      = ["api.dev.bank.example"]
# postgres_vault_admin_password: TF_VAR_postgres_vault_admin_password (CI masked var, rotated by Vault after first apply)
