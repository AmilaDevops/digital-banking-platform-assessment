# VMs for one self-managed (kubeadm) cluster:
#   - 3 control plane nodes (stacked etcd), API fronted by kube-vip VIP
#   - "system" pool for ingress, Argo CD, monitoring, Kyverno etc.
#   - one dedicated pool per backend service (accounts -> A, payments -> B)
# Kubernetes itself is installed by Ansible (roles/kubernetes_*); labels and
# taints defined here are carried into the inventory so there is one source of
# truth for which node belongs to which pool.

module "control_plane" {
  source = "../vsphere-vm-group"

  name_prefix        = "${var.cluster_name}-cp"
  instance_count     = var.control_plane.count
  cpu                = var.control_plane.cpu
  memory_mb          = var.control_plane.memory_mb
  reserve_memory     = true
  os_disk_gb         = 80
  data_disks         = [{ label = "etcd", size_gb = 40, thin = false }]
  ipv4_addresses     = var.control_plane.ips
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

module "pool" {
  source   = "../vsphere-vm-group"
  for_each = var.node_pools

  name_prefix        = "${var.cluster_name}-${each.key}"
  instance_count     = each.value.count
  cpu                = each.value.cpu
  memory_mb          = each.value.memory_mb
  os_disk_gb         = 100 # containerd image store lives on the OS disk
  ipv4_addresses     = each.value.ips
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
