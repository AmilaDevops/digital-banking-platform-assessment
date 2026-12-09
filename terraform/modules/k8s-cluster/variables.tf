variable "cluster_name" {
  description = "Short name, used as VM prefix, e.g. prd-k8s."
  type        = string
}

variable "api_vip" {
  description = "kube-vip virtual IP for the API server (must be in the k8s node subnet, outside the node IP range)."
  type        = string
}

variable "control_plane" {
  type = object({
    count     = number
    cpu       = number
    memory_mb = number
    ips       = list(string)
  })

  validation {
    condition     = contains([1, 3, 5], var.control_plane.count)
    error_message = "Control plane must have 1 (dev only), 3 or 5 members - etcd needs an odd quorum."
  }
}

variable "node_pools" {
  description = <<-EOT
    Node pools. Keys become the pool name (and the 'pool' node label).
    taints/labels are written to the inventory and applied by Ansible at join time.
  EOT
  type = map(object({
    count     = number
    cpu       = number
    memory_mb = number
    ips       = list(string)
    labels    = map(string)
    taints    = list(string) # key=value:Effect
  }))

  validation {
    condition     = alltrue([for k in ["system", "accounts", "payments"] : contains(keys(var.node_pools), k)])
    error_message = "Expected at least the system, accounts and payments pools."
  }
}
