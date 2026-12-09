variable "placement" {
  description = "Where VMs land in vSphere. Same object is passed to every component module."
  type        = object({
    datacenter_id            = string
    compute_cluster_id       = string
    resource_pool_id         = string
    datastore_id             = string
    folder                   = string
    template_name            = string
    fault_domains            = list(string)
    fault_domain_host_groups = map(string)
    dns_servers              = list(string)
    domain                   = string
    ssh_public_keys          = list(string)
    tag_ids                  = list(string)
  })
}

variable "network" {
  description = "Zone network from the vsphere-network module output."
  type        = object({
    network_id    = string
    gateway       = string
    prefix_length = number
  })
}
