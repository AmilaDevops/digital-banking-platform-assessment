# dev - on-prem stack
# Apply with: ./scripts/tf.sh onprem dev plan|apply

env             = "dev"
site            = "dc1"
vsphere_server  = "vcenter01.dc1.bank.local"
datacenter      = "DC1"
compute_cluster = "CL-NONPROD"
datastore       = "vsanDatastore-dev"
dvs_name        = "dvs-nonprod"
vm_template     = "tpl-ubuntu-2404-cis-v2026.11"

racks = {}

resource_pool = {
  cpu_reservation_mhz = 0
  mem_reservation_mb  = 0
  cpu_shares          = "low"
  mem_shares          = "low"
}

# Security zones. Gateways live on the internal firewall cluster.
zones = {
  dmz  = { vlan_id = 310, cidr = "10.30.10.0/24", gateway = "10.30.10.1" }
  app  = { vlan_id = 320, cidr = "10.30.20.0/23", gateway = "10.30.20.1" }
  data = { vlan_id = 330, cidr = "10.30.30.0/24", gateway = "10.30.30.1" }
  sec  = { vlan_id = 340, cidr = "10.30.40.0/24", gateway = "10.30.40.1" }
}

dns_servers = ["10.0.0.53", "10.0.1.53"]
domain      = "dev.dbp.bank.local"

ssh_public_keys = [
  "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPlaceholderReplaceWithAnsibleCIKey ansible-ci@dev",
]

k8s = {
  api_vip       = "10.30.20.5"
  metallb_pool  = "10.30.22.0/27" # routed via BGP, not part of the node VLAN
  control_plane = {
    count     = 1
    cpu       = 4
    memory_mb = 8192
    ips       = ["10.30.20.11"]
  }
  node_pools = {
    system = {
      count     = 2
      cpu       = 4
      memory_mb = 8192
      ips       = ["10.30.20.21", "10.30.20.22"]
      labels    = { "node-role.bank.io/system" = "true" }
      taints    = ["node-role.bank.io/system=true:NoSchedule"]
    }
    accounts = { # node group A
      count     = 2
      cpu       = 4
      memory_mb = 8192
      ips       = ["10.30.20.31", "10.30.20.32"]
      labels    = { "workload.bank.io/service" = "accounts" }
      taints    = ["workload.bank.io/service=accounts:NoSchedule"]
    }
    payments = { # node group B
      count     = 2
      cpu       = 4
      memory_mb = 8192
      ips       = ["10.30.20.41", "10.30.20.42"]
      labels    = { "workload.bank.io/service" = "payments" }
      taints    = ["workload.bank.io/service=payments:NoSchedule"]
    }
  }
}

postgres = {
  vip = "10.30.30.11" # dev: no HAProxy pair, point straight at the single node
  db  = {
    count        = 1
    cpu          = 2
    memory_mb    = 8192
    data_disk_gb = 100
    wal_disk_gb  = 20
    ips          = ["10.30.30.11"]
  }
  lb = {
    count = 0
    ips   = []
  }
}

vault = {
  count     = 1
  cpu       = 2
  memory_mb = 4096
  ips       = ["10.30.40.11"]
  vip       = "10.30.40.11" # dev: single node
}

static_web = {
  count = 1
  ips   = ["10.30.10.11"]
  vip   = "10.30.10.11" # dev: single node
}
