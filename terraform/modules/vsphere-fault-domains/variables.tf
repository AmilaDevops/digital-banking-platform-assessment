variable "env" {
  type = string
}

variable "datacenter_id" {
  type = string
}

variable "compute_cluster_id" {
  type = string
}

variable "racks" {
  description = "rack name => list of ESXi host names in that rack."
  type        = map(list(string))
}
