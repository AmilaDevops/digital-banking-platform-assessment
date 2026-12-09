# Private AKS cluster. Node pools mirror on-prem (system / accounts / payments
# with the same labels + taints) so the same Helm values work unchanged apart
# from the DR overlay. Workload pools idle at 1 node and are scaled up by the
# DR runbook (or the autoscaler) when traffic is failed over.

resource "azurerm_user_assigned_identity" "aks" {
  name                = "id-${local.name}-aks"
  location            = azurerm_resource_group.dr.location
  resource_group_name = azurerm_resource_group.dr.name
  tags                = local.tags
}

resource "azurerm_role_assignment" "aks_network" {
  scope                = azurerm_virtual_network.dr.id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.aks.principal_id
}

resource "azurerm_kubernetes_cluster" "dr" {
  name                = "aks-${local.name}"
  location            = azurerm_resource_group.dr.location
  resource_group_name = azurerm_resource_group.dr.name
  dns_prefix          = local.name
  kubernetes_version  = var.kubernetes_version
  sku_tier            = "Standard" # uptime SLA
  tags                = local.tags

  private_cluster_enabled             = true
  private_cluster_public_fqdn_enabled = false
  local_account_disabled              = true
  oidc_issuer_enabled                 = true
  workload_identity_enabled           = true
  azure_policy_enabled                = true
  automatic_upgrade_channel           = "patch"
  node_os_upgrade_channel             = "NodeImage"

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.aks.id]
  }

  azure_active_directory_role_based_access_control {
    tenant_id              = data.azurerm_client_config.current.tenant_id
    azure_rbac_enabled     = false # we use k8s RBAC bound to Entra groups, same model as on-prem OIDC
    admin_group_object_ids = var.aks_admin_group_ids
  }

  default_node_pool {
    name                         = "system"
    vm_size                      = "Standard_D4ds_v5"
    vnet_subnet_id               = azurerm_subnet.this["aks-system"].id
    zones                        = ["1", "2", "3"]
    auto_scaling_enabled         = true
    min_count                    = 3
    max_count                    = 5
    only_critical_addons_enabled = true
    os_sku                       = "AzureLinux"
    node_labels                  = { "node-role.bank.io/system" = "true" }

    upgrade_settings {
      max_surge = "33%"
    }
  }

  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
    network_policy      = "calico" # same policy engine as on-prem
    load_balancer_sku   = "standard"
    outbound_type       = "userDefinedRouting" # egress via on-prem / hub firewall
    pod_cidr            = var.aks_pod_cidr
    service_cidr        = var.aks_service_cidr
    dns_service_ip      = cidrhost(var.aks_service_cidr, 10)
  }

  oms_agent {
    log_analytics_workspace_id = azurerm_log_analytics_workspace.dr.id
  }

  maintenance_window_auto_upgrade {
    frequency   = "Weekly"
    interval    = 1
    duration    = 4
    day_of_week = "Sunday"
    start_time  = "01:00"
    utc_offset  = "+05:30"
  }

  depends_on = [azurerm_role_assignment.aks_network]
}

resource "azurerm_kubernetes_cluster_node_pool" "workload" {
  for_each = var.aks_workload_pools

  name                  = each.key
  kubernetes_cluster_id = azurerm_kubernetes_cluster.dr.id
  vm_size               = each.value.vm_size
  vnet_subnet_id        = azurerm_subnet.this["aks-workload"].id
  zones                 = ["1", "2", "3"]
  auto_scaling_enabled  = true
  min_count             = each.value.min_count
  max_count             = each.value.max_count
  os_sku                = "AzureLinux"
  node_labels           = each.value.labels
  node_taints           = each.value.taints
  tags                  = local.tags

  upgrade_settings {
    max_surge = "33%"
  }
}

resource "azurerm_role_assignment" "aks_acr_pull" {
  scope                = azurerm_container_registry.dr.id
  role_definition_name = "AcrPull"
  principal_id         = azurerm_kubernetes_cluster.dr.kubelet_identity[0].object_id
}

# Ship the API server audit log to Log Analytics; it is forwarded to the
# on-prem SIEM from there, so audit evidence is in one place for both sites.
resource "azurerm_monitor_diagnostic_setting" "aks" {
  name                       = "audit-to-law"
  target_resource_id         = azurerm_kubernetes_cluster.dr.id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.dr.id

  enabled_log {
    category = "kube-audit-admin"
  }
  enabled_log {
    category = "guard"
  }
  enabled_metric {
    category = "AllMetrics"
  }
}
