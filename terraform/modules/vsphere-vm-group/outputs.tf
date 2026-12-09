output "hosts" {
  description = "name => { ip, fault_domain, moid } - consumed by the ansible-inventory module."
  value       = {
    for name, m in local.members : name => {
      ip           = m.ip
      fault_domain = m.fault_domain
      moid         = vsphere_virtual_machine.this[name].moid
    }
  }
}

output "ids" {
  value = [for vm in vsphere_virtual_machine.this : vm.id]
}
