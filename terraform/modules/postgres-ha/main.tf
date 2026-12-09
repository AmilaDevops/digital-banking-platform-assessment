# Patroni cluster VMs (PostgreSQL + etcd for the DCS on the same three nodes)
# plus two small HAProxy/keepalived nodes that expose a stable VIP for
# read-write (5000) and read-only (5001) traffic.
#
# Databases stay on VMs rather than in Kubernetes on purpose: the DBA team
# already operates VMs, backup/patch processes are well understood, and it
# keeps the stateful blast radius out of the cluster.

module "db" {
  source = "../vsphere-vm-group"

  name_prefix    = "${var.name_prefix}-pg"
  instance_count = var.db.count
  cpu            = var.db.cpu
  memory_mb      = var.db.memory_mb
  reserve_memory = true
  os_disk_gb     = 60
  data_disks     = [
    { label = "pgdata", size_gb = var.db.data_disk_gb, thin = false },
    { label = "pgwal", size_gb = var.db.wal_disk_gb, thin = false },
  ]
  ipv4_addresses     = var.db.ips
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

module "lb" {
  source = "../vsphere-vm-group"
  count  = var.lb.count > 0 ? 1 : 0

  name_prefix        = "${var.name_prefix}-pglb"
  instance_count     = var.lb.count
  cpu                = 2
  memory_mb          = 2048
  ipv4_addresses     = var.lb.ips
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
