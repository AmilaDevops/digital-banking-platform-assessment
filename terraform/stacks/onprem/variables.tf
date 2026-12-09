variable "env" {
  type = string
  validation {
    condition     = contains(["dev", "staging", "prod"], var.env)
    error_message = "env must be dev, staging or prod."
  }
}

variable "site" {
  description = "Site code, e.g. dc1."
  type        = string
}

variable "vsphere_server" {
  type = string
}

variable "datacenter" {
  type = string
}

variable "compute_cluster" {
  type = string
}

variable "datastore" {
  description = "Datastore (or datastore cluster member) for VM disks. In prod this is the SAN-backed VMFS datastore with replication enabled."
  type        = string
}

variable "dvs_name" {
  type = string
}

variable "vm_template" {
  type = string
}

variable "racks" {
  description = "rack => ESXi hosts. Leave empty in dev (single rack / nested lab)."
  type        = map(list(string))
  default     = {}
}

variable "resource_pool" {
  description = "CPU/memory reservations for the env resource pool. prod gets reservations so dev/staging noise can't starve it."
  type        = object({
    cpu_reservation_mhz = number
    mem_reservation_mb  = number
    cpu_shares          = string
    mem_shares          = string
  })
}

variable "zones" {
  type = map(object({
    vlan_id = number
    cidr    = string
    gateway = string
  }))
}

variable "dns_servers" {
  type = list(string)
}

variable "domain" {
  type = string
}

variable "ssh_public_keys" {
  type = list(string)
}

variable "k8s" {
  type = object({
    api_vip       = string
    metallb_pool  = string # informational, consumed by platform values
    control_plane = object({ count = number, cpu = number, memory_mb = number, ips = list(string) })
    node_pools    = map(object({
      count     = number
      cpu       = number
      memory_mb = number
      ips       = list(string)
      labels    = map(string)
      taints    = list(string)
    }))
  })
}

variable "postgres" {
  type = object({
    vip = string
    db  = object({
      count        = number
      cpu          = number
      memory_mb    = number
      data_disk_gb = number
      wal_disk_gb  = number
      ips          = list(string)
    })
    lb = object({ count = number, ips = list(string) })
  })
}

variable "vault" {
  type = object({
    count     = number
    cpu       = number
    memory_mb = number
    ips       = list(string)
    vip       = string
  })
}

variable "static_web" {
  type = object({
    count = number
    ips   = list(string)
    vip   = string
  })
}

variable "tags" {
  description = "Extra vSphere tag names in the 'cost-center' category."
  type        = list(string)
  default     = []
}
