env                  = "staging"
kubernetes_api       = "https://10.20.20.5:6443"
kubernetes_ca_cert   = "REPLACE-WITH-CLUSTER-CA-PEM"
postgres_rw_endpoint = "pg-rw.staging.dbp.bank.local:5000"
ingress_domains      = ["api.staging.bank.example"]
# postgres_vault_admin_password: TF_VAR_postgres_vault_admin_password (CI masked var, rotated by Vault after first apply)
