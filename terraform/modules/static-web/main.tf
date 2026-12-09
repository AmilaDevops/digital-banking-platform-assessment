# NGINX static file servers for the customer SPA, in the DMZ behind the WAF.
# Two nodes + keepalived VIP. Deliberately not in Kubernetes: a static site
# doesn't need a scheduler, and keeping it outside means a cluster incident
# doesn't take the customer landing page down with it.

module "web" {
  source = "../vsphere-vm-group"

  name_prefix        = "${var.name_prefix}-web"
  instance_count     = var.instance_count
  cpu                = 2
  memory_mb          = 4096
  os_disk_gb         = 40
  data_disks         = [{ label = "cache", size_gb = 20 }]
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
