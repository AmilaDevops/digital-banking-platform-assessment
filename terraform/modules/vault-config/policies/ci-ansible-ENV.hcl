# Ansible runs: read infra secrets, issue host certificates.
path "kv-dbp-ENV/data/postgres/*" {
  capabilities = ["read"]
}
path "kv-dbp-ENV/data/kubernetes/*" {
  capabilities = ["read"]
}
path "kv-dbp-ENV/data/keepalived" {
  capabilities = ["read"]
}
path "kv-dbp-ENV/data/gitlab/argocd-deploy-token" {
  capabilities = ["read"]
}
path "pki-int-dbp-ENV/issue/server" {
  capabilities = ["create", "update"]
}
