output "aks_id" {
  value = azurerm_kubernetes_cluster.dr.id
}

output "aks_private_fqdn" {
  value = azurerm_kubernetes_cluster.dr.private_fqdn
}

output "acr_login_server" {
  value = azurerm_container_registry.dr.login_server
}

output "unseal_key_vault" {
  value = {
    vault_name = azurerm_key_vault.unseal.name
    key_name   = azurerm_key_vault_key.vault_unseal.name
    tenant_id  = data.azurerm_client_config.current.tenant_id
  }
}

output "backup_storage_account" {
  value = azurerm_storage_account.backup.name
}

output "pg_standby_ips" {
  value = [for n in azurerm_network_interface.pg : n.private_ip_address]
}

output "pg_lb_ip" {
  value = azurerm_lb.pg.frontend_ip_configuration[0].private_ip_address
}
