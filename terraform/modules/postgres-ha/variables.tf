variable "name_prefix" {
  type = string
}

variable "vip" {
  description = "keepalived VIP that applications connect to."
  type        = string
}

variable "db" {
  type = object({
    count        = number
    cpu          = number
    memory_mb    = number
    data_disk_gb = number
    wal_disk_gb  = number
    ips          = list(string)
  })
}

variable "lb" {
  description = "HAProxy+keepalived pair. count = 0 in dev (apps talk to the single node directly)."
  type        = object({
    count = number
    ips   = list(string)
  })
  default = { count = 0, ips = [] }
}
