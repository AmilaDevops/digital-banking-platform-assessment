variable "env" {
  type = string
}

variable "datacenter_id" {
  type = string
}

variable "dvs_name" {
  type = string
}

variable "zones" {
  description = "Security zone => VLAN + subnet. Subnet is informational here (used for outputs / inventory), the gateway lives on the firewall."
  type        = map(object({
    vlan_id = number
    cidr    = string
    gateway = string
  }))

  validation {
    condition     = alltrue([for z in values(var.zones) : z.vlan_id > 1 && z.vlan_id < 4095])
    error_message = "VLAN IDs must be between 2 and 4094."
  }
}

variable "active_uplinks" {
  type    = list(string)
  default = ["uplink1"]
}

variable "standby_uplinks" {
  type    = list(string)
  default = ["uplink2"]
}
