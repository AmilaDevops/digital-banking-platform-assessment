# One DRS host group per rack. VM groups created by vsphere-vm-group are pinned
# to these with "should" rules, which gives us rack-level spread for the
# control plane, each node pool, Patroni and Vault.

data "vsphere_host" "this" {
  for_each = toset(flatten(values(var.racks)))

  name          = each.key
  datacenter_id = var.datacenter_id
}

resource "vsphere_compute_cluster_host_group" "rack" {
  for_each = var.racks

  name               = "${var.env}-hg-${each.key}"
  compute_cluster_id = var.compute_cluster_id
  host_system_ids    = [for h in each.value : data.vsphere_host.this[h].id]
}
