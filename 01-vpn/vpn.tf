# ==============================================================================
# VPN: BOTH SIDES
# ==============================================================================
#
# Two tunnels, one per GCP HA VPN interface, each to one of the Azure
# gateway's two public IPs, with a BGP session on each:
#
#   tunnel  GCP interface  Azure IP  BGP /30           Azure      GCP
#   1       0              IP 0      169.254.21.0/30   .21.1      .21.2
#   2       1              IP 1      169.254.22.0/30   .22.1      .22.2
#
# Build order, which Terraform works out from the references:
#
#   Azure public IPs (seconds) --> GCP external VPN gateway --> GCP tunnels,
#                                  Cloud Router interfaces and BGP peers
#   GCP HA VPN gateway IPs ------> Azure local network gateways
#   Azure VPN gateway (20+ minutes) --> Azure connections
#
# GCP's tunnels wait in "first handshake" until the Azure gateway exists.
# ==============================================================================

locals {
  tunnels = {
    tunnel1 = { index = 0, azure_bgp_ip = "169.254.21.1", gcp_bgp_ip = "169.254.21.2" }
    tunnel2 = { index = 1, azure_bgp_ip = "169.254.22.1", gcp_bgp_ip = "169.254.22.2" }
  }
}

# One pre-shared key per tunnel, used on both ends.
resource "random_password" "psk" {
  for_each = local.tunnels
  length   = 32
  special  = false
}

# ==============================================================================
# AZURE VPN GATEWAY: ACTIVE-ACTIVE, BGP
# ==============================================================================
#
# VpnGw1AZ is the smallest zone-redundant SKU; its public IPs must be
# Standard and zone-redundant. Active-active gives the gateway two
# instances, each with its own public IP and its own APIPA BGP address,
# matching GCP's two interfaces.
# ==============================================================================

resource "azurerm_public_ip" "vpn" {
  for_each            = local.tunnels
  name                = "azure-gcp-vpn-gw-ip-${each.value.index}"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
  allocation_method   = "Static"
  sku                 = "Standard"
  zones               = ["1", "2", "3"]
}

resource "azurerm_virtual_network_gateway" "vpn" {
  name                = "azure-gcp-vpn-gw"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name

  type          = "Vpn"
  vpn_type      = "RouteBased"
  sku           = var.azure_gateway_sku
  generation    = "Generation1"
  active_active = true
  bgp_enabled   = true

  dynamic "ip_configuration" {
    for_each = local.tunnels
    content {
      name                          = "gw-ip-${ip_configuration.value.index}"
      public_ip_address_id          = azurerm_public_ip.vpn[ip_configuration.key].id
      private_ip_address_allocation = "Dynamic"
      subnet_id                     = azurerm_subnet.gateway.id
    }
  }

  bgp_settings {
    asn = var.azure_asn

    dynamic "peering_addresses" {
      for_each = local.tunnels
      content {
        ip_configuration_name = "gw-ip-${peering_addresses.value.index}"
        apipa_addresses       = [peering_addresses.value.azure_bgp_ip]
      }
    }
  }

  # While a VPN gateway deploys, Azure holds every other change to its VNet:
  # a NIC or NSG association started alongside it waits the full 20+
  # minutes. Building the VM side first keeps the gateway the only long wait.
  depends_on = [
    azurerm_subnet_network_security_group_association.vm,
    azurerm_linux_virtual_machine.vm,
  ]
}

# ==============================================================================
# GCP HA VPN GATEWAY AND CLOUD ROUTER
# ==============================================================================

resource "google_compute_ha_vpn_gateway" "gw" {
  name    = "azure-gcp-vpn-gw"
  region  = var.gcp_region
  network = google_compute_network.lab.id
}

# DEFAULT advertise mode: the router advertises every subnet in the VPC,
# here 10.0.1.0/24.
resource "google_compute_router" "router" {
  name    = "azure-gcp-vpn-router"
  region  = var.gcp_region
  network = google_compute_network.lab.id

  bgp {
    asn = var.gcp_asn
  }
}

# GCP's picture of Azure: the gateway's two public IPs.
resource "google_compute_external_vpn_gateway" "azure" {
  name            = "azure-gcp-vpn-azure-gw"
  redundancy_type = "TWO_IPS_REDUNDANCY"

  dynamic "interface" {
    for_each = local.tunnels
    content {
      id         = interface.value.index
      ip_address = azurerm_public_ip.vpn[interface.key].ip_address
    }
  }
}

resource "google_compute_vpn_tunnel" "azure" {
  for_each = local.tunnels

  name                            = "azure-gcp-vpn-${each.key}"
  region                          = var.gcp_region
  vpn_gateway                     = google_compute_ha_vpn_gateway.gw.id
  vpn_gateway_interface           = each.value.index
  peer_external_gateway           = google_compute_external_vpn_gateway.azure.id
  peer_external_gateway_interface = each.value.index
  shared_secret                   = random_password.psk[each.key].result
  router                          = google_compute_router.router.id
  ike_version                     = 2
}

resource "google_compute_router_interface" "azure" {
  for_each   = local.tunnels
  name       = "azure-gcp-vpn-if-${each.key}"
  region     = var.gcp_region
  router     = google_compute_router.router.name
  ip_range   = "${each.value.gcp_bgp_ip}/30"
  vpn_tunnel = google_compute_vpn_tunnel.azure[each.key].name
}

resource "google_compute_router_peer" "azure" {
  for_each                  = local.tunnels
  name                      = "azure-gcp-vpn-peer-${each.key}"
  region                    = var.gcp_region
  router                    = google_compute_router.router.name
  interface                 = google_compute_router_interface.azure[each.key].name
  peer_ip_address           = each.value.azure_bgp_ip
  peer_asn                  = var.azure_asn
  advertised_route_priority = 100
}

# ==============================================================================
# AZURE SIDE OF THE TUNNELS
# ==============================================================================
#
# One local network gateway per GCP interface: its public IP, plus the
# Cloud Router's ASN and BGP address on that tunnel. No address space: the
# GCP prefixes arrive over BGP.
# ==============================================================================

resource "azurerm_local_network_gateway" "gcp" {
  for_each            = local.tunnels
  name                = "azure-gcp-vpn-lng-gcp-if${each.value.index}"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
  gateway_address     = google_compute_ha_vpn_gateway.gw.vpn_interfaces[each.value.index].ip_address

  bgp_settings {
    asn                 = var.gcp_asn
    bgp_peering_address = each.value.gcp_bgp_ip
  }
}

# The IPsec policy is one proposal GCP accepts, so both ends agree on the
# first try: IKEv2, AES-256, SHA-256, DH group 14, PFS on.
#
# custom_bgp_addresses picks which APIPA address each gateway instance uses
# on this connection. Only one instance has a tunnel GCP accepts (GCP's
# tunnel names one Azure IP), and that instance's address is the one in the
# Cloud Router's /30.
resource "azurerm_virtual_network_gateway_connection" "gcp" {
  for_each            = local.tunnels
  name                = "azure-gcp-vpn-conn-gcp-${each.key}"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name

  type                       = "IPsec"
  connection_protocol        = "IKEv2"
  virtual_network_gateway_id = azurerm_virtual_network_gateway.vpn.id
  local_network_gateway_id   = azurerm_local_network_gateway.gcp[each.key].id
  shared_key                 = random_password.psk[each.key].result
  bgp_enabled                = true

  custom_bgp_addresses {
    primary   = local.tunnels.tunnel1.azure_bgp_ip
    secondary = local.tunnels.tunnel2.azure_bgp_ip
  }

  ipsec_policy {
    ike_encryption   = "AES256"
    ike_integrity    = "SHA256"
    dh_group         = "DHGroup14"
    ipsec_encryption = "AES256"
    ipsec_integrity  = "SHA256"
    pfs_group        = "PFS2048"
    sa_lifetime      = 3600
  }
}
