variable "name_prefix" {
  type = string
}

variable "instance_count" {
  type    = number
  default = 2
}

variable "ips" {
  type = list(string)
}

variable "vip" {
  type = string
}
