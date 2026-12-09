output "zones" {
  value = {
    for k, z in var.zones : k => {
      network_id    = vsphere_distributed_port_group.zone[k].id
      cidr          = z.cidr
      gateway       = z.gateway
      prefix_length = tonumber(split("/", z.cidr)[1])
    }
  }
}
