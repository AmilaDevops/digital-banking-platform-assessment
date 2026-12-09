# Port groups on the existing distributed switch, one per security zone.
# Routing and inter-zone filtering happen on the perimeter / internal firewall
# pair (owned by the network team); see docs/network-firewall-matrix.md for the
# rule set this design expects. We only create the L2 segments here.

data "vsphere_distributed_virtual_switch" "dvs" {
  name          = var.dvs_name
  datacenter_id = var.datacenter_id
}

resource "vsphere_distributed_port_group" "zone" {
  for_each = var.zones

  name                            = "${var.env}-${each.key}-vl${each.value.vlan_id}"
  distributed_virtual_switch_uuid = data.vsphere_distributed_virtual_switch.dvs.id
  vlan_id                         = each.value.vlan_id

  # Hardening defaults - reject promiscuous / MAC changes / forged transmits.
  # MetalLB in BGP mode doesn't need promiscuous mode (unlike L2 mode with
  # some NIC drivers), which is one of the reasons we use BGP.
  allow_promiscuous      = false
  allow_mac_changes      = false
  allow_forged_transmits = false

  active_uplinks  = var.active_uplinks
  standby_uplinks = var.standby_uplinks
}
