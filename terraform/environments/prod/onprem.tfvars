# prod - on-prem stack
# Apply with: ./scripts/tf.sh onprem prod plan|apply

env             = "prod"
site            = "dc1"
vsphere_server  = "vcenter01.dc1.bank.local"
datacenter      = "DC1"
compute_cluster = "CL-PROD"
datastore       = "san-prod-vmfs01"
dvs_name        = "dvs-prod"
vm_template     = "tpl-ubuntu-2404-cis-v2026.11"

racks = {
  "rack-a" = ["esx-prd-01.dc1.bank.local", "esx-prd-02.dc1.bank.local"]
  "rack-b" = ["esx-prd-03.dc1.bank.local", "esx-prd-04.dc1.bank.local"]
  "rack-c" = ["esx-prd-05.dc1.bank.local", "esx-prd-06.dc1.bank.local"]
}

resource_pool = {
  cpu_reservation_mhz = 64000
  mem_reservation_mb  = 262144
  cpu_shares          = "high"
  mem_shares          = "high"
}

# Security zones. Gateways live on the internal firewall cluster.
zones = {
  dmz  = { vlan_id = 110, cidr = "10.10.10.0/24", gateway = "10.10.10.1" }
  app  = { vlan_id = 120, cidr = "10.10.20.0/23", gateway = "10.10.20.1" }
  data = { vlan_id = 130, cidr = "10.10.30.0/24", gateway = "10.10.30.1" }
  sec  = { vlan_id = 140, cidr = "10.10.40.0/24", gateway = "10.10.40.1" }
}

dns_servers = ["10.0.0.53", "10.0.1.53"]
domain      = "prod.dbp.bank.local"

ssh_public_keys = [
  "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPlaceholderReplaceWithAnsibleCIKey ansible-ci@prod",
]

k8s = {
  api_vip       = "10.10.20.5"
  metallb_pool  = "10.10.22.0/27" # routed via BGP, not part of the node VLAN
  control_plane = {
    count     = 3
    cpu       = 8
    memory_mb = 16384
    ips       = ["10.10.20.11", "10.10.20.12", "10.10.20.13"]
  }
  node_pools = {
    system = {
      count     = 3
      cpu       = 8
      memory_mb = 32768
      ips       = ["10.10.20.21", "10.10.20.22", "10.10.20.23"]
      labels    = { "node-role.bank.io/system" = "true" }
      taints    = ["node-role.bank.io/system=true:NoSchedule"]
    }
    accounts = { # node group A
      count     = 3
      cpu       = 8
      memory_mb = 16384
      ips       = ["10.10.20.31", "10.10.20.32", "10.10.20.33"]
      labels    = { "workload.bank.io/service" = "accounts" }
      taints    = ["workload.bank.io/service=accounts:NoSchedule"]
    }
    payments = { # node group B
      count     = 3
      cpu       = 8
      memory_mb = 16384
      ips       = ["10.10.20.41", "10.10.20.42", "10.10.20.43"]
      labels    = { "workload.bank.io/service" = "payments" }
      taints    = ["workload.bank.io/service=payments:NoSchedule"]
    }
  }
}

postgres = {
  vip = "10.10.30.10"
  db  = {
    count        = 3
    cpu          = 8
    memory_mb    = 32768
    data_disk_gb = 500
    wal_disk_gb  = 100
    ips          = ["10.10.30.11", "10.10.30.12", "10.10.30.13"]
  }
  lb = {
    count = 2
    ips   = ["10.10.30.21", "10.10.30.22"]
  }
}

vault = {
  count     = 3
  cpu       = 2
  memory_mb = 8192
  ips       = ["10.10.40.11", "10.10.40.12", "10.10.40.13"]
  vip       = "10.10.40.10"
}

static_web = {
  count = 2
  ips   = ["10.10.10.11", "10.10.10.12"]
  vip   = "10.10.10.10"
}
