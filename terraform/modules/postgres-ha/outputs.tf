output "vip" {
  value = var.vip
}

output "db_hosts" {
  value = module.db.hosts
}

output "lb_hosts" {
  value = try(module.lb[0].hosts, {})
}
