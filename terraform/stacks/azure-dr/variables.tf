# Mirrors modules/azure-dr/variables.tf - see the module for descriptions.

variable "env" {
  type = string
}

variable "location" {
  description = "DR region. Must be approved by compliance for cross-border replication of customer data."
  type        = string
}

variable "tags" {
  type    = map(string)
  default = {}
}

variable "vnet_cidr" {
  type = string
}

variable "subnets" {
  description = "Must contain GatewaySubnet, aks-system, aks-workload, data, private-endpoints."
  type        = map(string)

  validation {
    condition     = alltrue([for s in ["GatewaySubnet", "aks-system", "aks-workload", "data", "private-endpoints"] : contains(keys(var.subnets), s)])
    error_message = "Missing one of the required subnets."
  }
}

variable "dns_servers" {
  type = list(string)
}

variable "onprem_data_cidrs" {
  type = list(string)
}

variable "onprem_mgmt_cidrs" {
  type = list(string)
}

variable "onprem_vpn_peer_ip" {
  type = string
}

variable "onprem_bgp_asn" {
  type = number
}

variable "onprem_bgp_peer_ip" {
  type = string
}

variable "azure_bgp_asn" {
  type    = number
  default = 65515
}

variable "vpn_shared_key" {
  description = "IPsec PSK, read from Vault by the pipeline (TF_VAR_vpn_shared_key)."
  type        = string
  sensitive   = true
}

variable "vault_unseal_principal_id" {
  description = "Object ID of the service principal HashiCorp Vault uses for azurekeyvault auto-unseal."
  type        = string
}

variable "kubernetes_version" {
  description = "Keep within one minor of the on-prem cluster."
  type        = string
}

variable "aks_admin_group_ids" {
  type = list(string)
}

variable "aks_pod_cidr" {
  type = string
}

variable "aks_service_cidr" {
  type = string
}

variable "aks_workload_pools" {
  type = map(object({
    vm_size   = string
    min_count = number
    max_count = number
    labels    = map(string)
    taints    = list(string)
  }))
}

variable "pg_standby_count" {
  type    = number
  default = 3
}

variable "pg_vm_size" {
  type    = string
  default = "Standard_E8ds_v5"
}

variable "pg_data_disk_gb" {
  type    = number
  default = 512
}

variable "ssh_public_key" {
  type = string
}
