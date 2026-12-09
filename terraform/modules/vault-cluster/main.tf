# Vault (integrated Raft storage) on dedicated VMs in the security/management
# zone. Kept outside Kubernetes so that the cluster can be rebuilt without
# touching the secret store, and so that Vault is available to bootstrap the
# cluster itself.

module "vault" {
  source = "../vsphere-vm-group"

  name_prefix        = "${var.name_prefix}-vault"
  instance_count     = var.instance_count
  cpu                = var.cpu
  memory_mb          = var.memory_mb
  reserve_memory     = true # no swapping / ballooning of key material
  os_disk_gb         = 40
  data_disks         = [{ label = "raft", size_gb = 50, thin = false }]
  ipv4_addresses     = var.ips
  network_id         = var.network.network_id
  ipv4_gateway       = var.network.gateway
  ipv4_prefix_length = var.network.prefix_length

  datacenter_id            = var.placement.datacenter_id
  compute_cluster_id       = var.placement.compute_cluster_id
  resource_pool_id         = var.placement.resource_pool_id
  datastore_id             = var.placement.datastore_id
  folder                   = var.placement.folder
  template_name            = var.placement.template_name
  fault_domains            = var.placement.fault_domains
  fault_domain_host_groups = var.placement.fault_domain_host_groups
  dns_servers              = var.placement.dns_servers
  domain                   = var.placement.domain
  ssh_public_keys          = var.placement.ssh_public_keys
  tag_ids                  = var.placement.tag_ids
}
