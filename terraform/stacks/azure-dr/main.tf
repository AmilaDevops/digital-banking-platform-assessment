module "dr" {
  source = "../../modules/azure-dr"

  env      = var.env
  location = var.location
  tags     = var.tags

  vnet_cidr   = var.vnet_cidr
  subnets     = var.subnets
  dns_servers = var.dns_servers

  onprem_data_cidrs  = var.onprem_data_cidrs
  onprem_mgmt_cidrs  = var.onprem_mgmt_cidrs
  onprem_vpn_peer_ip = var.onprem_vpn_peer_ip
  onprem_bgp_asn     = var.onprem_bgp_asn
  onprem_bgp_peer_ip = var.onprem_bgp_peer_ip
  vpn_shared_key     = var.vpn_shared_key

  vault_unseal_principal_id = var.vault_unseal_principal_id

  kubernetes_version  = var.kubernetes_version
  aks_admin_group_ids = var.aks_admin_group_ids
  aks_pod_cidr        = var.aks_pod_cidr
  aks_service_cidr    = var.aks_service_cidr
  aks_workload_pools  = var.aks_workload_pools

  pg_standby_count = var.pg_standby_count
  ssh_public_key   = var.ssh_public_key
}

output "dr" {
  value = {
    aks_private_fqdn = module.dr.aks_private_fqdn
    acr              = module.dr.acr_login_server
    unseal           = module.dr.unseal_key_vault
    backup_account   = module.dr.backup_storage_account
    pg_standby_ips   = module.dr.pg_standby_ips
    pg_lb_ip         = module.dr.pg_lb_ip
  }
}
