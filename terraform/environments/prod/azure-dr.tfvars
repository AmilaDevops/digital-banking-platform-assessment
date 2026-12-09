# prod - Azure warm-standby DR site
env      = "prod"
location = "centralindia" # nearest region with 3 AZs; cross-border replication approved by compliance (assumption, see README)

tags = {
  cost-center         = "digital-banking"
  data-classification = "confidential"
  owner               = "platform-team"
}

vnet_cidr = "10.50.0.0/16"
subnets   = {
  GatewaySubnet       = "10.50.0.0/27"
  "private-endpoints" = "10.50.0.64/26"
  waf                 = "10.50.0.128/26" # Application Gateway WAF_v2 in front of the AKS ILB during DR
  data                = "10.50.1.0/24"
  "aks-system"        = "10.50.4.0/24"
  "aks-workload"      = "10.50.8.0/22"
}
dns_servers = ["10.0.0.53", "10.0.1.53"]

onprem_data_cidrs  = ["10.10.30.0/24"]
onprem_mgmt_cidrs  = ["10.10.40.0/24", "10.0.40.0/24"]
onprem_vpn_peer_ip = "203.0.113.10" # DC1 internet edge firewall (documentation range)
onprem_bgp_asn     = 65010
onprem_bgp_peer_ip = "10.0.255.1"
# vpn_shared_key comes from Vault: TF_VAR_vpn_shared_key

vault_unseal_principal_id = "00000000-0000-0000-0000-000000000000" # sp-hcvault-unseal (replace)

kubernetes_version  = "1.36"
aks_admin_group_ids = ["00000000-0000-0000-0000-000000000000"] # grp-platform-k8s-admins (replace)
aks_pod_cidr        = "172.20.0.0/16"
aks_service_cidr    = "172.21.0.0/16"

aks_workload_pools = {
  accounts = {
    vm_size   = "Standard_D8ds_v5"
    min_count = 1 # warm standby; DR runbook raises to 3
    max_count = 6
    labels    = { "workload.bank.io/service" = "accounts" }
    taints    = ["workload.bank.io/service=accounts:NoSchedule"]
  }
  payments = {
    vm_size   = "Standard_D8ds_v5"
    min_count = 1
    max_count = 6
    labels    = { "workload.bank.io/service" = "payments" }
    taints    = ["workload.bank.io/service=payments:NoSchedule"]
  }
}

pg_standby_count = 3 # 3 so etcd has quorum and sync replication works after promotion
ssh_public_key   = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPlaceholderReplaceWithAnsibleCIKey ansible-ci@prod"
