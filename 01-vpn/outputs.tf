output "azure_resource_group" {
  value = azurerm_resource_group.lab.name
}

output "azure_vm_name" {
  value = azurerm_linux_virtual_machine.vm.name
}

output "azure_vm_ip" {
  value = azurerm_network_interface.vm.private_ip_address
}

output "azure_gateway" {
  value = azurerm_virtual_network_gateway.vpn.name
}

output "azure_gateway_ips" {
  value = [for k in sort(keys(local.tunnels)) : azurerm_public_ip.vpn[k].ip_address]
}

output "azure_connections" {
  value = [for k in sort(keys(local.tunnels)) : azurerm_virtual_network_gateway_connection.gcp[k].name]
}

output "gcp_region" {
  value = var.gcp_region
}

output "gcp_zone" {
  value = var.gcp_zone
}

output "gcp_vm_name" {
  value = google_compute_instance.vm.name
}

output "gcp_vm_ip" {
  value = google_compute_instance.vm.network_interface[0].network_ip
}

output "gcp_router" {
  value = google_compute_router.router.name
}

output "gcp_gateway_ips" {
  value = google_compute_ha_vpn_gateway.gw.vpn_interfaces[*].ip_address
}

output "gcp_tunnels" {
  value = [for k in sort(keys(local.tunnels)) : google_compute_vpn_tunnel.azure[k].name]
}
