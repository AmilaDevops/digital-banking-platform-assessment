variable "name_prefix" {
  type = string
}

variable "instance_count" {
  type    = number
  default = 3

  validation {
    condition     = contains([1, 3, 5], var.instance_count)
    error_message = "Raft needs 1 (dev), 3 or 5 voters."
  }
}

variable "cpu" {
  type    = number
  default = 2
}

variable "memory_mb" {
  type    = number
  default = 8192
}

variable "ips" {
  type = list(string)
}

variable "vip" {
  description = "keepalived VIP / DNS name target for vault.<domain>."
  type        = string
}
