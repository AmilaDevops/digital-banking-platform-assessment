output "names" {
  description = "Sorted rack names - pass to vm groups as fault_domains."
  value       = sort(keys(var.racks))
}

output "host_groups" {
  value = { for k, v in vsphere_compute_cluster_host_group.rack : k => v.name }
}
