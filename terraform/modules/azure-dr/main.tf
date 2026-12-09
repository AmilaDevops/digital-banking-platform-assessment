# Warm-standby DR site in Azure.
#
# Why Azure at all for an on-prem bank: the bank has one primary DC and the
# second DC is not yet available. Renting a second colo for a DR footprint
# that is idle 99% of the time is expensive; a warm standby in Azure that is
# scaled up only during a DR event or test is a fraction of the cost. Data
# replicated here is encrypted in transit (IPsec/ExpressRoute + TLS) and at
# rest with keys the bank controls. Region choice is subject to regulator
# approval for cross-border data - see docs/dr-bcp.md.
#
# What lives here:
#   - private AKS cluster (same Helm charts, same Argo CD apps, DR values)
#   - Patroni standby cluster VMs (streaming replica of on-prem primary)
#   - ACR (Harbor replicates signed images here)
#   - Key Vault (HSM-backed key used for Vault auto-unseal, both sites)
#   - immutable storage for pgBackRest repo2 + Velero + Vault snapshots
#   - site-to-site VPN to the primary DC (ExpressRoute is the target state)

locals {
  name = "dbp-${var.env}-dr"
  tags = merge(var.tags, {
    environment = var.env
    role        = "disaster-recovery"
    managed-by  = "terraform"
  })
}

data "azurerm_client_config" "current" {}

resource "azurerm_resource_group" "dr" {
  name     = "rg-${local.name}"
  location = var.location
  tags     = local.tags
}

# --- network -----------------------------------------------------------------

resource "azurerm_virtual_network" "dr" {
  name                = "vnet-${local.name}"
  location            = azurerm_resource_group.dr.location
  resource_group_name = azurerm_resource_group.dr.name
  address_space       = [var.vnet_cidr]
  dns_servers         = var.dns_servers # on-prem DNS over the tunnel
  tags                = local.tags
}

resource "azurerm_subnet" "this" {
  for_each = var.subnets

  name                              = each.key
  resource_group_name               = azurerm_resource_group.dr.name
  virtual_network_name              = azurerm_virtual_network.dr.name
  address_prefixes                  = [each.value]
  private_endpoint_network_policies = "Enabled"
}

resource "azurerm_network_security_group" "data" {
  name                = "nsg-${local.name}-data"
  location            = azurerm_resource_group.dr.location
  resource_group_name = azurerm_resource_group.dr.name
  tags                = local.tags

  security_rule {
    name                       = "pg-from-aks"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_ranges    = ["5432", "5433"]
    source_address_prefixes    = [var.subnets["aks-workload"]]
    destination_address_prefix = var.subnets["data"]
  }

  security_rule {
    name                       = "replication-from-onprem"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_ranges    = ["5432", "8008"]
    source_address_prefixes    = var.onprem_data_cidrs
    destination_address_prefix = var.subnets["data"]
  }

  security_rule {
    name                       = "ssh-from-mgmt"
    priority                   = 120
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefixes    = var.onprem_mgmt_cidrs
    destination_address_prefix = var.subnets["data"]
  }

  security_rule {
    name                       = "deny-all-inbound"
    priority                   = 4096
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "data" {
  subnet_id                 = azurerm_subnet.this["data"].id
  network_security_group_id = azurerm_network_security_group.data.id
}

# Site-to-site VPN. Replace with ExpressRoute private peering when the circuit
# is delivered; the rest of the module doesn't care which one carries traffic.
resource "azurerm_public_ip" "vpngw" {
  name                = "pip-${local.name}-vpngw"
  location            = azurerm_resource_group.dr.location
  resource_group_name = azurerm_resource_group.dr.name
  allocation_method   = "Static"
  sku                 = "Standard"
  zones               = ["1", "2", "3"]
  tags                = local.tags
}

resource "azurerm_virtual_network_gateway" "vpn" {
  name                = "vgw-${local.name}"
  location            = azurerm_resource_group.dr.location
  resource_group_name = azurerm_resource_group.dr.name
  type                = "Vpn"
  vpn_type            = "RouteBased"
  sku                 = "VpnGw2AZ"
  generation          = "Generation2"
  bgp_enabled         = true
  tags                = local.tags

  ip_configuration {
    name                 = "default"
    public_ip_address_id = azurerm_public_ip.vpngw.id
    subnet_id            = azurerm_subnet.this["GatewaySubnet"].id
  }

  bgp_settings {
    asn = var.azure_bgp_asn
  }
}

resource "azurerm_local_network_gateway" "onprem" {
  name                = "lgw-${local.name}-dc1"
  location            = azurerm_resource_group.dr.location
  resource_group_name = azurerm_resource_group.dr.name
  gateway_address     = var.onprem_vpn_peer_ip
  tags                = local.tags

  bgp_settings {
    asn                 = var.onprem_bgp_asn
    bgp_peering_address = var.onprem_bgp_peer_ip
  }
}

resource "azurerm_virtual_network_gateway_connection" "onprem" {
  name                       = "cn-${local.name}-dc1"
  location                   = azurerm_resource_group.dr.location
  resource_group_name        = azurerm_resource_group.dr.name
  type                       = "IPsec"
  virtual_network_gateway_id = azurerm_virtual_network_gateway.vpn.id
  local_network_gateway_id   = azurerm_local_network_gateway.onprem.id
  shared_key                 = var.vpn_shared_key
  bgp_enabled                = true
  tags                       = local.tags

  ipsec_policy {
    ike_encryption   = "GCMAES256"
    ike_integrity    = "SHA384"
    dh_group         = "ECP384"
    ipsec_encryption = "GCMAES256"
    ipsec_integrity  = "GCMAES256"
    pfs_group        = "ECP384"
    sa_lifetime      = 27000
  }
}

# --- logging -----------------------------------------------------------------

resource "azurerm_log_analytics_workspace" "dr" {
  name                = "log-${local.name}"
  location            = azurerm_resource_group.dr.location
  resource_group_name = azurerm_resource_group.dr.name
  sku                 = "PerGB2018"
  retention_in_days   = 90 # long-term retention is in the on-prem SIEM
  tags                = local.tags
}
