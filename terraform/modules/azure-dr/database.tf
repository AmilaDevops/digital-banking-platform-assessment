# Patroni standby cluster: continuously replays WAL streamed from the on-prem
# primary (Patroni "standby_cluster" config, see ansible/roles/patroni). On a
# DR declaration it is promoted with `patronictl edit-config` removing the
# standby_cluster section. Configured by the same Ansible role as on-prem.

resource "azurerm_network_interface" "pg" {
  count = var.pg_standby_count

  name                = "nic-${local.name}-pg-${count.index + 1}"
  location            = azurerm_resource_group.dr.location
  resource_group_name = azurerm_resource_group.dr.name
  tags                = local.tags

  ip_configuration {
    name                          = "primary"
    subnet_id                     = azurerm_subnet.this["data"].id
    private_ip_address_allocation = "Static"
    private_ip_address            = cidrhost(var.subnets["data"], 11 + count.index)
  }
}

resource "azurerm_linux_virtual_machine" "pg" {
  count = var.pg_standby_count

  name                            = "vm-${local.name}-pg-${count.index + 1}"
  location                        = azurerm_resource_group.dr.location
  resource_group_name             = azurerm_resource_group.dr.name
  size                            = var.pg_vm_size
  zone                            = tostring((count.index % 3) + 1)
  admin_username                  = "ansible"
  disable_password_authentication = true
  network_interface_ids           = [azurerm_network_interface.pg[count.index].id]
  encryption_at_host_enabled      = true
  secure_boot_enabled             = true
  vtpm_enabled                    = true
  tags                            = merge(local.tags, { ansible_group = "patroni_dr" })

  admin_ssh_key {
    username   = "ansible"
    public_key = var.ssh_public_key
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Premium_ZRS"
    disk_size_gb         = 64
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }

  identity {
    type = "SystemAssigned"
  }

  lifecycle {
    ignore_changes = [source_image_reference]
  }
}

resource "azurerm_managed_disk" "pgdata" {
  count = var.pg_standby_count

  name                 = "disk-${local.name}-pg-${count.index + 1}-data"
  location             = azurerm_resource_group.dr.location
  resource_group_name  = azurerm_resource_group.dr.name
  storage_account_type = "PremiumV2_LRS"
  create_option        = "Empty"
  disk_size_gb         = var.pg_data_disk_gb
  zone                 = tostring((count.index % 3) + 1)
  tags                 = local.tags
}

resource "azurerm_virtual_machine_data_disk_attachment" "pgdata" {
  count = var.pg_standby_count

  managed_disk_id    = azurerm_managed_disk.pgdata[count.index].id
  virtual_machine_id = azurerm_linux_virtual_machine.pg[count.index].id
  lun                = 0
  caching            = "None"
}

# Internal load balancer in front of the standby cluster - the Azure
# equivalent of the on-prem HAProxy pair. Probes hit the Patroni REST API, so
# after promotion traffic follows whoever is leader:
#   5432 -> /primary (read-write)     5433 -> /replica (read-only)
resource "azurerm_lb" "pg" {
  name                = "lbi-${local.name}-pg"
  location            = azurerm_resource_group.dr.location
  resource_group_name = azurerm_resource_group.dr.name
  sku                 = "Standard"
  tags                = local.tags

  frontend_ip_configuration {
    name                          = "pg"
    subnet_id                     = azurerm_subnet.this["data"].id
    private_ip_address_allocation = "Static"
    private_ip_address            = cidrhost(var.subnets["data"], 10)
    zones                         = ["1", "2", "3"]
  }
}

resource "azurerm_lb_backend_address_pool" "pg" {
  name            = "patroni"
  loadbalancer_id = azurerm_lb.pg.id
}

resource "azurerm_network_interface_backend_address_pool_association" "pg" {
  count = var.pg_standby_count

  network_interface_id    = azurerm_network_interface.pg[count.index].id
  ip_configuration_name   = "primary"
  backend_address_pool_id = azurerm_lb_backend_address_pool.pg.id
}

resource "azurerm_lb_probe" "pg" {
  for_each = { primary = "/primary", replica = "/replica?lag=10MB" }

  name                = each.key
  loadbalancer_id     = azurerm_lb.pg.id
  protocol            = "Https"
  port                = 8008
  request_path        = each.value
  interval_in_seconds = 5
  number_of_probes    = 2
}

resource "azurerm_lb_rule" "pg" {
  for_each = { rw = { port = 5432, probe = "primary" }, ro = { port = 5433, probe = "replica" } }

  name                           = "pg-${each.key}"
  loadbalancer_id                = azurerm_lb.pg.id
  frontend_ip_configuration_name = "pg"
  protocol                       = "Tcp"
  frontend_port                  = each.value.port
  backend_port                   = 5432
  backend_address_pool_ids       = [azurerm_lb_backend_address_pool.pg.id]
  probe_id                       = azurerm_lb_probe.pg[each.value.probe].id
  idle_timeout_in_minutes        = 30
  tcp_reset_enabled              = true
}
