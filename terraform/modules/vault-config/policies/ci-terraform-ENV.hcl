# Terraform runs: vCenter credentials for this env only (dynamic would be
# better - the vSphere secrets plugin is on the backlog).
path "kv-dbp-ENV/data/terraform/vsphere" {
  capabilities = ["read"]
}
path "kv-dbp-ENV/data/terraform/azure-vpn" {
  capabilities = ["read"]
}
