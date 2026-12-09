variable "env" {
  type = string
}

variable "output_path" {
  type = string
}

variable "all_hosts_flat" {
  description = "name => { ip, fault_domain } for every non-worker VM."
  type        = map(object({
    ip           = string
    fault_domain = optional(string)
  }))
}

variable "groups" {
  description = "Ansible group => list of host names (must exist in all_hosts_flat)."
  type        = map(list(string))
}

variable "k8s_node_pools" {
  description = "Output node_pools of the k8s-cluster module."
  type        = map(object({
    hosts = map(object({
      ip           = string
      fault_domain = optional(string)
      moid         = optional(string)
    }))
    labels = map(string)
    taints = list(string)
  }))
}

variable "global_vars" {
  type    = map(string)
  default = {}
}
