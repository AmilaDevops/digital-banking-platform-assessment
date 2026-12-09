# Governance for the cloud part of the estate. On-prem we enforce with
# Kyverno; Azure Policy covers the Azure resources themselves and (through the
# AKS add-on, which runs Gatekeeper) the DR cluster as a second line behind
# the same Kyverno policies Argo CD deploys there.

# Built-in initiative: "Kubernetes cluster pod security restricted standards
# for Linux-based workloads".
resource "azurerm_resource_group_policy_assignment" "aks_pss_restricted" {
  name                 = "aks-pss-restricted"
  resource_group_id    = azurerm_resource_group.dr.id
  policy_definition_id = "/providers/Microsoft.Authorization/policySetDefinitions/42b8ef37-b724-4e24-bbc8-7a7708edfe00"
  enforce              = var.env == "prod"
  parameters           = jsonencode({
    effect             = { value = var.env == "prod" ? "deny" : "audit" }
    excludedNamespaces = { value = ["kube-system", "gatekeeper-system", "azure-arc", "calico-system", "tigera-operator"] }
  })
}

# Built-in: "Allowed locations" - keep everything in the approved DR region.
resource "azurerm_resource_group_policy_assignment" "allowed_locations" {
  name                 = "allowed-locations"
  resource_group_id    = azurerm_resource_group.dr.id
  policy_definition_id = "/providers/Microsoft.Authorization/policyDefinitions/e56962a6-4747-49cd-b67b-bf8b01975c4c"
  parameters           = jsonencode({
    listOfAllowedLocations = { value = [var.location] }
  })
}

# Built-in: "Storage accounts should disable public network access".
resource "azurerm_resource_group_policy_assignment" "storage_no_public" {
  name                 = "storage-no-public-access"
  resource_group_id    = azurerm_resource_group.dr.id
  policy_definition_id = "/providers/Microsoft.Authorization/policyDefinitions/b2982f36-99f2-4db5-8eff-283140c09693"
  parameters           = jsonencode({
    effect = { value = "Deny" }
  })
}
