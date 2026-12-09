# staging - on-prem stack
# Apply with: ./scripts/tf.sh onprem staging plan|apply

env             = "staging"
site            = "dc1"
vsphere_server  = "vcenter01.dc1.bank.local"
datacenter      = "DC1"
compute_cluster = "CL-NONPROD"
datastore       = "san-staging-vmfs01"
dvs_name        = "dvs-nonprod"
vm_template     = "tpl-ubuntu-2404-cis-v2026.11"

racks = {
  "rack-a" = ["esx-stg-01.dc1.bank.local", "esx-stg-02.dc1.bank.local"]
  "rack-b" = ["esx-stg-03.dc1.bank.local", "esx-stg-04.dc1.bank.local"]
}

resource_pool = {
  cpu_reservation_mhz = 8000
  mem_reservation_mb  = 32768
  cpu_shares          = "normal"
  mem_shares          = "normal"
}

# Security zones. Gateways live on the internal firewall cluster.
zones = {
  dmz  = { vlan_id = 210, cidr = "10.20.10.0/24", gateway = "10.20.10.1" }
  app  = { vlan_id = 220, cidr = "10.20.20.0/23", gateway = "10.20.20.1" }
  data = { vlan_id = 230, cidr = "10.20.30.0/24", gateway = "10.20.30.1" }
  sec  = { vlan_id = 240, cidr = "10.20.40.0/24", gateway = "10.20.40.1" }
}

dns_servers = ["10.0.0.53", "10.0.1.53"]
domain      = "staging.dbp.bank.local"

ssh_public_keys = [
  "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPlaceholderReplaceWithAnsibleCIKey ansible-ci@staging",
]

k8s = {
  api_vip       = "10.20.20.5"
  metallb_pool  = "10.20.22.0/27" # routed via BGP, not part of the node VLAN
  control_plane = {
    count     = 3
    cpu       = 4
    memory_mb = 8192
    ips       = ["10.20.20.11", "10.20.20.12", "10.20.20.13"]
  }
  node_pools = {
    system = {
      count     = 2
      cpu       = 8
      memory_mb = 16384
      ips       = ["10.20.20.21", "10.20.20.22"]
      labels    = { "node-role.bank.io/system" = "true" }
      taints    = ["node-role.bank.io/system=true:NoSchedule"]
    }
    accounts = { # node group A
      count     = 2
      cpu       = 4
      memory_mb = 8192
      ips       = ["10.20.20.31", "10.20.20.32"]
      labels    = { "workload.bank.io/service" = "accounts" }
      taints    = ["workload.bank.io/service=accounts:NoSchedule"]
    }
    payments = { # node group B
      count     = 2
      cpu       = 4
      memory_mb = 8192
      ips       = ["10.20.20.41", "10.20.20.42"]
      labels    = { "workload.bank.io/service" = "payments" }
      taints    = ["workload.bank.io/service=payments:NoSchedule"]
    }
  }
}

postgres = {
  vip = "10.20.30.10"
  db  = {
    count        = 3
    cpu          = 4
    memory_mb    = 16384
    data_disk_gb = 200
    wal_disk_gb  = 50
    ips          = ["10.20.30.11", "10.20.30.12", "10.20.30.13"]
  }
  lb = {
    count = 2
    ips   = ["10.20.30.21", "10.20.30.22"]
  }
}

vault = {
  count     = 3
  cpu       = 2
  memory_mb = 8192
  ips       = ["10.20.40.11", "10.20.40.12", "10.20.40.13"]
  vip       = "10.20.40.10"
}

static_web = {
  count = 2
  ips   = ["10.20.10.11", "10.20.10.12"]
  vip   = "10.20.10.10"
}
