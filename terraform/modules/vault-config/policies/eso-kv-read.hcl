# External Secrets Operator: read-only on the platform's KV paths.
path "kv-dbp-ENV/data/dbp/*" {
  capabilities = ["read"]
}
path "kv-dbp-ENV/metadata/dbp/*" {
  capabilities = ["read", "list"]
}
