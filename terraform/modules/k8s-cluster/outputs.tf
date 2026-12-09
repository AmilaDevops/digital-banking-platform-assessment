output "api_vip" {
  value = var.api_vip
}

output "control_plane" {
  value = module.control_plane.hosts
}

output "node_pools" {
  value = {
    for pool, m in module.pool : pool => {
      hosts  = m.hosts
      labels = var.node_pools[pool].labels
      taints = var.node_pools[pool].taints
    }
  }
}
