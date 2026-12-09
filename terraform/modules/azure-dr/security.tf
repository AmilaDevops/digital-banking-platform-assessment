# --- Key Vault: HSM-backed unseal key for HashiCorp Vault --------------------
# Vault OSS can't use an on-prem HSM via PKCS#11 (Enterprise feature), so the
# auto-unseal key lives in a Premium (HSM-backed) Key Vault. Both the on-prem
# and DR Vault clusters unseal with it. Access is via a dedicated service
# principal restricted to wrapKey/unwrapKey/get on this one key.

resource "azurerm_key_vault" "unseal" {
  name                          = substr(replace("kv-${local.name}-unseal", "-", ""), 0, 24)
  location                      = azurerm_resource_group.dr.location
  resource_group_name           = azurerm_resource_group.dr.name
  tenant_id                     = data.azurerm_client_config.current.tenant_id
  sku_name                      = "premium"
  rbac_authorization_enabled    = true
  purge_protection_enabled      = true
  soft_delete_retention_days    = 90
  public_network_access_enabled = false
  tags                          = local.tags

  network_acls {
    default_action = "Deny"
    bypass         = "None"
  }
}

resource "azurerm_key_vault_key" "vault_unseal" {
  name         = "hashicorp-vault-unseal"
  key_vault_id = azurerm_key_vault.unseal.id
  key_type     = "RSA-HSM"
  key_size     = 3072
  key_opts     = ["wrapKey", "unwrapKey"]

  rotation_policy {
    automatic {
      time_before_expiry = "P30D"
    }
    expire_after         = "P1Y"
    notify_before_expiry = "P45D"
  }
}

resource "azurerm_role_assignment" "vault_unseal" {
  scope                = "${azurerm_key_vault.unseal.id}/keys/${azurerm_key_vault_key.vault_unseal.name}"
  role_definition_name = "Key Vault Crypto Service Encryption User"
  principal_id         = var.vault_unseal_principal_id
}

resource "azurerm_private_endpoint" "kv" {
  name                = "pe-${local.name}-kv"
  location            = azurerm_resource_group.dr.location
  resource_group_name = azurerm_resource_group.dr.name
  subnet_id           = azurerm_subnet.this["private-endpoints"].id
  tags                = local.tags

  private_service_connection {
    name                           = "kv"
    private_connection_resource_id = azurerm_key_vault.unseal.id
    subresource_names              = ["vault"]
    is_manual_connection           = false
  }
}

# --- Container registry (replication target for Harbor) ----------------------

resource "azurerm_container_registry" "dr" {
  name                          = replace("acr${local.name}", "-", "")
  location                      = azurerm_resource_group.dr.location
  resource_group_name           = azurerm_resource_group.dr.name
  sku                           = "Premium" # needed for private endpoint
  admin_enabled                 = false
  public_network_access_enabled = false
  zone_redundancy_enabled       = true
  tags                          = local.tags
}

resource "azurerm_private_endpoint" "acr" {
  name                = "pe-${local.name}-acr"
  location            = azurerm_resource_group.dr.location
  resource_group_name = azurerm_resource_group.dr.name
  subnet_id           = azurerm_subnet.this["private-endpoints"].id
  tags                = local.tags

  private_service_connection {
    name                           = "acr"
    private_connection_resource_id = azurerm_container_registry.dr.id
    subresource_names              = ["registry"]
    is_manual_connection           = false
  }
}

# --- Backup storage (pgBackRest repo2, Velero, Vault raft snapshots) ---------
# Immutable (WORM) policy protects backups from ransomware / a compromised
# admin account: nothing can delete or overwrite a blob for 35 days.

resource "azurerm_storage_account" "backup" {
  name                            = substr(replace("st${local.name}bkp", "-", ""), 0, 24)
  location                        = azurerm_resource_group.dr.location
  resource_group_name             = azurerm_resource_group.dr.name
  account_tier                    = "Standard"
  account_replication_type        = "ZRS"
  min_tls_version                 = "TLS1_2"
  public_network_access_enabled   = false
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = false
  https_traffic_only_enabled      = true
  tags                            = local.tags

  blob_properties {
    versioning_enabled = true
    delete_retention_policy {
      days = 35
    }
    container_delete_retention_policy {
      days = 35
    }
  }

  immutability_policy {
    allow_protected_append_writes = true
    state                         = "Unlocked" # lock after the first successful DR test
    period_since_creation_in_days = 35
  }
}

resource "azurerm_storage_container" "backup" {
  for_each              = toset(["pgbackrest", "velero", "vault-snapshots"])
  name                  = each.key
  storage_account_id    = azurerm_storage_account.backup.id
  container_access_type = "private"
}

resource "azurerm_private_endpoint" "blob" {
  name                = "pe-${local.name}-blob"
  location            = azurerm_resource_group.dr.location
  resource_group_name = azurerm_resource_group.dr.name
  subnet_id           = azurerm_subnet.this["private-endpoints"].id
  tags                = local.tags

  private_service_connection {
    name                           = "blob"
    private_connection_resource_id = azurerm_storage_account.backup.id
    subresource_names              = ["blob"]
    is_manual_connection           = false
  }
}
