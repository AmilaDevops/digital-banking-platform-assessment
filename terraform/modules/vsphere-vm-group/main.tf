# Generic "group of identical VMs" building block. Everything else (k8s node
# pools, patroni, vault, static web) is a thin wrapper around this so that the
# cloning / cloud-init / DRS placement logic lives in exactly one place.

locals {
  # Spread members round-robin over the fault domains (racks). With 3 racks and
  # 3 members you get one per rack; with 6 members, two per rack.
  members = {
    for i in range(var.instance_count) : format("%s-%02d", var.name_prefix, i + 1) => {
      index        = i
      ip           = var.ipv4_addresses[i]
      fault_domain = length(var.fault_domains) > 0 ? var.fault_domains[i % length(var.fault_domains)] : null
    }
  }

  fqdn_suffix = var.domain == "" ? "" : ".${var.domain}"
}

data "vsphere_virtual_machine" "template" {
  name          = var.template_name
  datacenter_id = var.datacenter_id
}

resource "vsphere_virtual_machine" "this" {
  for_each = local.members

  name             = each.key
  resource_pool_id = var.resource_pool_id
  datastore_id     = var.datastore_id
  folder           = var.folder

  num_cpus               = var.cpu
  num_cores_per_socket   = var.cpu
  memory                 = var.memory_mb
  memory_reservation     = var.reserve_memory ? var.memory_mb : 0
  cpu_hot_add_enabled    = false
  memory_hot_add_enabled = false

  guest_id  = data.vsphere_virtual_machine.template.guest_id
  firmware  = data.vsphere_virtual_machine.template.firmware
  scsi_type = data.vsphere_virtual_machine.template.scsi_type

  # Required by the vSphere CSI driver to map PVs to disks inside the guest.
  enable_disk_uuid = true

  # Secure boot / vTPM only make sense if the template was built for EFI.
  efi_secure_boot_enabled = data.vsphere_virtual_machine.template.firmware == "efi" ? var.secure_boot : false

  network_interface {
    network_id   = var.network_id
    adapter_type = data.vsphere_virtual_machine.template.network_interface_types[0]
  }

  disk {
    label            = "os"
    unit_number      = 0
    size             = max(var.os_disk_gb, data.vsphere_virtual_machine.template.disks[0].size)
    thin_provisioned = data.vsphere_virtual_machine.template.disks[0].thin_provisioned
  }

  dynamic "disk" {
    for_each = var.data_disks
    content {
      label            = disk.value.label
      unit_number      = disk.key + 1
      size             = disk.value.size_gb
      thin_provisioned = lookup(disk.value, "thin", true)
      datastore_id     = lookup(disk.value, "datastore_id", null)
    }
  }

  clone {
    template_uuid = data.vsphere_virtual_machine.template.id
  }

  # Ubuntu templates are built with Packer and have cloud-init's VMware
  # datasource enabled, so we hand over network + bootstrap user via guestinfo.
  extra_config = {
    "guestinfo.metadata" = base64gzip(templatefile("${path.module}/templates/metadata.yaml.tftpl", {
      hostname    = each.key
      ip          = each.value.ip
      prefix      = var.ipv4_prefix_length
      gateway     = var.ipv4_gateway
      dns_servers = var.dns_servers
      dns_search  = var.domain
    }))
    "guestinfo.metadata.encoding" = "gzip+base64"
    "guestinfo.userdata"          = base64gzip(templatefile("${path.module}/templates/userdata.yaml.tftpl", {
      hostname        = each.key
      fqdn            = "${each.key}${local.fqdn_suffix}"
      bootstrap_user  = var.bootstrap_user
      ssh_public_keys = var.ssh_public_keys
    }))
    "guestinfo.userdata.encoding" = "gzip+base64"
  }

  tags = var.tag_ids

  wait_for_guest_net_timeout = 10

  lifecycle {
    # Day-2 is Ansible's job. A re-rendered cloud-init payload or a template
    # rebuild must never cause Terraform to destroy a running node.
    ignore_changes = [
      clone[0].template_uuid,
      extra_config,
      annotation,
    ]
    precondition {
      condition     = length(var.ipv4_addresses) >= var.instance_count
      error_message = "ipv4_addresses must contain at least instance_count entries."
    }
  }
}

# Keep members of the same group on different ESXi hosts. Not mandatory, so a
# host in maintenance mode doesn't block HA restarts - Kubernetes / Patroni
# handle the "two on one host" case for the duration of the maintenance.
resource "vsphere_compute_cluster_vm_anti_affinity_rule" "spread_hosts" {
  count = var.anti_affinity && var.instance_count > 1 ? 1 : 0

  name                = "${var.name_prefix}-spread-hosts"
  compute_cluster_id  = var.compute_cluster_id
  virtual_machine_ids = [for vm in vsphere_virtual_machine.this : vm.id]
  mandatory           = false
}

# Rack placement: one DRS VM group per fault domain, pinned with a "should run
# on" rule to the host group of that rack (host groups come from the
# vsphere-fault-domains module).
locals {
  vms_by_fd = {
    for fd in distinct(compact([for m in local.members : m.fault_domain])) :
    fd => [for name, m in local.members : vsphere_virtual_machine.this[name].id if m.fault_domain == fd]
  }
}

resource "vsphere_compute_cluster_vm_group" "fd" {
  for_each = local.vms_by_fd

  name                = "${var.name_prefix}-${each.key}"
  compute_cluster_id  = var.compute_cluster_id
  virtual_machine_ids = each.value
}

resource "vsphere_compute_cluster_vm_host_rule" "fd" {
  for_each = local.vms_by_fd

  name                     = "${var.name_prefix}-${each.key}-should-run"
  compute_cluster_id       = var.compute_cluster_id
  vm_group_name            = vsphere_compute_cluster_vm_group.fd[each.key].name
  affinity_host_group_name = var.fault_domain_host_groups[each.key]
  mandatory                = false
}
