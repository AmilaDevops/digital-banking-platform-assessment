terraform {
  required_version = ">= 1.9.0"

  required_providers {
    vsphere = {
      source  = "vmware/vsphere"
      version = "~> 2.15"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }

  # GitLab-managed Terraform state (HTTP backend). Gives us locking, versioned
  # state, encryption at rest and project-level RBAC without running another
  # service. Address / lock URLs are passed per environment:
  #   terraform init -backend-config=../../environments/<env>/onprem.backend.hcl
  # Credentials come from TF_HTTP_USERNAME / TF_HTTP_PASSWORD (CI job token in
  # the pipeline, a personal access token for break-glass local runs).
  backend "http" {}
}

provider "vsphere" {
  # VSPHERE_USER / VSPHERE_PASSWORD are injected by the pipeline from Vault
  # (short-lived, per-run credentials for a dedicated svc-terraform-<env> account
  # whose vCenter role is limited to the env folder / resource pool).
  vsphere_server       = var.vsphere_server
  allow_unverified_ssl = false
}
