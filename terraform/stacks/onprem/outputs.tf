output "k8s_api_endpoint" {
  value = "https://${var.k8s.api_vip}:6443"
}

output "postgres_vip" {
  value = var.postgres.vip
}

output "vault_addr" {
  value = "https://${var.vault.vip}:8200"
}

output "spa_vip" {
  value = var.static_web.vip
}

output "inventory_path" {
  value = module.inventory.path
}
