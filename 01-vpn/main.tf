# ==============================================================================
# AZURE <-> GCP SITE-TO-SITE VPN LAB
# ==============================================================================
#
# One Azure VNet and one GCP VPC joined by two IPsec tunnels with BGP, with
# no on-premises gear in between: each cloud's managed VPN gateway is the
# other one's "customer" device.
#
#   GCP   10.0.0.0/16    VPC, HA VPN gateway (two public IPs), external VPN
#                        gateway (Azure's two IPs), Cloud Router, tunnels
#   Azure 172.16.0.0/16  VNet, active-active VPN gateway (VpnGw1AZ, two
#                        public IPs, BGP), two local network gateways
#                        (GCP's two IPs), two connections
#
# This is Google's documented layout for Azure, the one that carries the HA
# VPN 99.99% SLA: GCP interface 0 to Azure IP 0, GCP interface 1 to Azure
# IP 1, a BGP session on each.
#
# GCP's HA VPN only does dynamic routing, so BGP is on at both ends. The BGP
# addresses come from Azure's APIPA ranges, 169.254.21.x and 169.254.22.x,
# the only link-local ranges an Azure VPN gateway accepts.
#
# Each side has one small Ubuntu 26.04 VM with no public IP and no internet
# path. It serves "Hello from <cloud>" on port 80 (python3, already on the
# image, so nothing is installed). GCP's VM is reached with SSH through IAP,
# Azure's with Run Command.
# ==============================================================================

terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.0"
    }
    google = {
      source  = "hashicorp/google"
      version = "~> 8.12"
    }
    tls = {
      source = "hashicorp/tls"
    }
    local = {
      source = "hashicorp/local"
    }
    random = {
      source = "hashicorp/random"
    }
  }
}

locals {
  credentials = jsondecode(file("${path.module}/../credentials.json"))
}

provider "azurerm" {
  features {}
}

provider "google" {
  project     = local.credentials.project_id
  credentials = file("${path.module}/../credentials.json")
  region      = var.gcp_region
}

# ------------------------------------------------------------------------------
# Variables
# ------------------------------------------------------------------------------

variable "azure_location" {
  description = "Azure region for the VNet and VPN gateway."
  type        = string
  default     = "eastus"
}

variable "gcp_region" {
  description = "GCP region for the subnet, HA VPN gateway and Cloud Router."
  type        = string
  default     = "us-east4"
}

variable "gcp_zone" {
  description = "GCP zone for the VM."
  type        = string
  default     = "us-east4-a"
}

variable "gcp_cidr" {
  description = "GCP address space."
  type        = string
  default     = "10.0.0.0/16"
}

variable "gcp_vm_subnet" {
  description = "GCP subnet for the VM, advertised to Azure over BGP."
  type        = string
  default     = "10.0.1.0/24"
}

variable "azure_cidr" {
  description = "Azure VNet address space, advertised to GCP over BGP."
  type        = string
  default     = "172.16.0.0/16"
}

variable "azure_vm_subnet" {
  description = "Azure subnet for the VM."
  type        = string
  default     = "172.16.1.0/24"
}

variable "azure_gateway_subnet" {
  description = "Azure GatewaySubnet (a /27 is the recommended minimum)."
  type        = string
  default     = "172.16.255.0/27"
}

variable "azure_gateway_sku" {
  description = "Azure VPN gateway SKU. The non-AZ SKUs (VpnGw1-5) were retired in September 2026."
  type        = string
  default     = "VpnGw1AZ"
}

variable "azure_asn" {
  description = "BGP ASN of the Azure VPN gateway (65515 is Azure's default)."
  type        = number
  default     = 65515
}

variable "gcp_asn" {
  description = "BGP ASN of the GCP Cloud Router."
  type        = number
  default     = 64514
}

variable "gcp_machine_type" {
  description = "GCP VM size."
  type        = string
  default     = "e2-small"
}

variable "azure_vm_size" {
  description = "Azure VM size."
  type        = string
  default     = "Standard_B2s"
}
