locals {
  env_short = { dev = "dev", staging = "stg", prod = "prd" }[var.env]
  prefix    = "${local.env_short}-${var.site}" # dev-dc1, stg-dc1, prd-dc1
}

# --- existing vSphere objects ---------------------------------------------

data "vsphere_datacenter" "dc" {
  name = var.datacenter
}

data "vsphere_compute_cluster" "cluster" {
  name          = var.compute_cluster
  datacenter_id = data.vsphere_datacenter.dc.id
}

data "vsphere_datastore" "ds" {
  name          = var.datastore
  datacenter_id = data.vsphere_datacenter.dc.id
}

# Tag categories are vCenter-global and created once by the platform team
# (see docs/assumptions). We only add the env tag.
data "vsphere_tag_category" "environment" {
  name = "environment"
}

resource "vsphere_tag" "env" {
  name        = var.env
  category_id = data.vsphere_tag_category.environment.id
  description = "Managed by terraform - digital banking platform"
}

# --- per-env folder + resource pool ----------------------------------------

resource "vsphere_folder" "env" {
  path          = "dbp/${var.env}"
  type          = "vm"
  datacenter_id = data.vsphere_datacenter.dc.id
}

resource "vsphere_resource_pool" "env" {
  name                    = "dbp-${var.env}"
  parent_resource_pool_id = data.vsphere_compute_cluster.cluster.resource_pool_id

  cpu_reservation    = var.resource_pool.cpu_reservation_mhz
  cpu_expandable     = true
  cpu_share_level    = var.resource_pool.cpu_shares
  memory_reservation = var.resource_pool.mem_reservation_mb
  memory_expandable  = true
  memory_share_level = var.resource_pool.mem_shares
}

module "network" {
  source = "../../modules/vsphere-network"

  env           = var.env
  datacenter_id = data.vsphere_datacenter.dc.id
  dvs_name      = var.dvs_name
  zones         = var.zones
}

module "fault_domains" {
  source = "../../modules/vsphere-fault-domains"

  env                = var.env
  datacenter_id      = data.vsphere_datacenter.dc.id
  compute_cluster_id = data.vsphere_compute_cluster.cluster.id
  racks              = var.racks
}

locals {
  placement = {
    datacenter_id            = data.vsphere_datacenter.dc.id
    compute_cluster_id       = data.vsphere_compute_cluster.cluster.id
    resource_pool_id         = vsphere_resource_pool.env.id
    datastore_id             = data.vsphere_datastore.ds.id
    folder                   = vsphere_folder.env.path
    template_name            = var.vm_template
    fault_domains            = module.fault_domains.names
    fault_domain_host_groups = module.fault_domains.host_groups
    dns_servers              = var.dns_servers
    domain                   = var.domain
    ssh_public_keys          = var.ssh_public_keys
    tag_ids                  = [vsphere_tag.env.id]
  }

  zone = module.network.zones
}

# --- workloads ---------------------------------------------------------------

module "k8s" {
  source = "../../modules/k8s-cluster"

  cluster_name  = "${local.prefix}-k8s"
  api_vip       = var.k8s.api_vip
  control_plane = var.k8s.control_plane
  node_pools    = var.k8s.node_pools
  placement     = local.placement
  network       = local.zone["app"]
}

module "postgres" {
  source = "../../modules/postgres-ha"

  name_prefix = local.prefix
  vip         = var.postgres.vip
  db          = var.postgres.db
  lb          = var.postgres.lb
  placement   = local.placement
  network     = local.zone["data"]
}

module "vault" {
  source = "../../modules/vault-cluster"

  name_prefix    = local.prefix
  instance_count = var.vault.count
  cpu            = var.vault.cpu
  memory_mb      = var.vault.memory_mb
  ips            = var.vault.ips
  vip            = var.vault.vip
  placement      = local.placement
  network        = local.zone["sec"]
}

module "static_web" {
  source = "../../modules/static-web"

  name_prefix    = local.prefix
  instance_count = var.static_web.count
  ips            = var.static_web.ips
  vip            = var.static_web.vip
  placement      = local.placement
  network        = local.zone["dmz"]
}

module "inventory" {
  source = "../../modules/ansible-inventory"

  env         = var.env
  output_path = "${path.root}/../../../ansible/inventories/${var.env}/hosts.yml"

  all_hosts_flat = merge(
    module.k8s.control_plane,
    module.postgres.db_hosts,
    module.postgres.lb_hosts,
    module.vault.hosts,
    module.static_web.hosts,
  )

  groups = {
    k8s_control_plane = keys(module.k8s.control_plane)
    patroni           = keys(module.postgres.db_hosts)
    pg_lb             = keys(module.postgres.lb_hosts)
    vault             = keys(module.vault.hosts)
    spa_web           = keys(module.static_web.hosts)
  }

  k8s_node_pools = module.k8s.node_pools

  global_vars = {
    k8s_api_vip  = var.k8s.api_vip
    metallb_pool = var.k8s.metallb_pool
    pg_vip       = var.postgres.vip
    vault_vip    = var.vault.vip
    spa_vip      = var.static_web.vip
    domain       = var.domain
  }
}
