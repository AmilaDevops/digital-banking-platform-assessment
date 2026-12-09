variable "name_prefix" {
  description = "VM name prefix, e.g. prd-k8s-pay. Members become <prefix>-01, -02..."
  type        = string
}

variable "instance_count" {
  type = number
}

variable "cpu" {
  type    = number
  default = 2
}

variable "memory_mb" {
  type    = number
  default = 4096
}

variable "reserve_memory" {
  description = "Fully reserve memory (recommended for control plane / databases so ballooning never touches them)."
  type        = bool
  default     = false
}

variable "os_disk_gb" {
  type    = number
  default = 60
}

variable "data_disks" {
  description = "Extra disks. Order matters (unit_number = index + 1)."
  type        = list(object({
    label        = string
    size_gb      = number
    thin         = optional(bool, true)
    datastore_id = optional(string)
  }))
  default = []
}

variable "secure_boot" {
  type    = bool
  default = true
}

# --- placement -------------------------------------------------------------

variable "datacenter_id" {
  type = string
}

variable "compute_cluster_id" {
  type = string
}

variable "resource_pool_id" {
  type = string
}

variable "datastore_id" {
  type = string
}

variable "folder" {
  type = string
}

variable "template_name" {
  description = "Packer-built, CIS-baselined Ubuntu 24.04 template."
  type        = string
}

variable "anti_affinity" {
  type    = bool
  default = true
}

variable "fault_domains" {
  description = "Ordered list of fault domain (rack) names to spread members over. Empty = no rack pinning."
  type        = list(string)
  default     = []
}

variable "fault_domain_host_groups" {
  description = "Map fault domain name -> DRS host group name."
  type        = map(string)
  default     = {}
}

variable "tag_ids" {
  type    = list(string)
  default = []
}

# --- network ---------------------------------------------------------------

variable "network_id" {
  type = string
}

variable "ipv4_addresses" {
  description = "Static IPs, one per member, in order. IPAM is the source of truth; we don't do DHCP for servers."
  type        = list(string)
}

variable "ipv4_prefix_length" {
  type = number
}

variable "ipv4_gateway" {
  type = string
}

variable "dns_servers" {
  type = list(string)
}

variable "domain" {
  type    = string
  default = ""
}

# --- bootstrap -------------------------------------------------------------

variable "bootstrap_user" {
  type    = string
  default = "ansible"
}

variable "ssh_public_keys" {
  type = list(string)
}
