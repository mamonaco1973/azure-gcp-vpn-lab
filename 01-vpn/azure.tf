# ==============================================================================
# AZURE SIDE
# ==============================================================================
#
# A VNet with a VM subnet and the GatewaySubnet the VPN gateway lives in. The
# VM subnet has default outbound access turned off and no NAT gateway: the
# only way in or out is the VPN. Run Command still works, because the VM
# agent talks to the Azure host, not the internet.
# ==============================================================================

resource "azurerm_resource_group" "lab" {
  name     = "azure-gcp-vpn-rg"
  location = var.azure_location
}

resource "azurerm_virtual_network" "lab" {
  name                = "azure-gcp-vpn-vnet"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
  address_space       = [var.azure_cidr]
}

resource "azurerm_subnet" "vm" {
  name                            = "vm-subnet"
  resource_group_name             = azurerm_resource_group.lab.name
  virtual_network_name            = azurerm_virtual_network.lab.name
  address_prefixes                = [var.azure_vm_subnet]
  default_outbound_access_enabled = false
}

# The name is fixed: Azure only puts a VPN gateway in a subnet called
# GatewaySubnet.
resource "azurerm_subnet" "gateway" {
  name                 = "GatewaySubnet"
  resource_group_name  = azurerm_resource_group.lab.name
  virtual_network_name = azurerm_virtual_network.lab.name
  address_prefixes     = [var.azure_gateway_subnet]
}

# ------------------------------------------------------------------------------
# Network security group: HTTP and ping from the GCP VPC
# ------------------------------------------------------------------------------

resource "azurerm_network_security_group" "vm" {
  name                = "azure-gcp-vpn-vm-nsg"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name

  security_rule {
    name                       = "http-from-gcp"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "80"
    source_address_prefix      = var.gcp_cidr
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "ping-from-gcp"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Icmp"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = var.gcp_cidr
    destination_address_prefix = "*"
  }

  # Azure's built-in AllowVnetInBound rule covers address space reached
  # through the VPN gateway too, so without this every port would be
  # open to GCP.
  security_rule {
    name                       = "deny-other-from-gcp"
    priority                   = 4000
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = var.gcp_cidr
    destination_address_prefix = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "vm" {
  subnet_id                 = azurerm_subnet.vm.id
  network_security_group_id = azurerm_network_security_group.vm.id
}

# ------------------------------------------------------------------------------
# VM
# ------------------------------------------------------------------------------

resource "tls_private_key" "vm" {
  algorithm = "ED25519"
}


resource "azurerm_network_interface" "vm" {
  name                = "azure-gcp-vpn-azure-vm-nic"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name

  ip_configuration {
    name                          = "internal"
    subnet_id                     = azurerm_subnet.vm.id
    private_ip_address_allocation = "Dynamic"
  }
}

resource "azurerm_linux_virtual_machine" "vm" {
  name                  = "azure-gcp-vpn-azure-vm"
  location              = azurerm_resource_group.lab.location
  resource_group_name   = azurerm_resource_group.lab.name
  size                  = var.azure_vm_size
  admin_username        = "ubuntu"
  network_interface_ids = [azurerm_network_interface.vm.id]

  admin_ssh_key {
    username   = "ubuntu"
    public_key = tls_private_key.vm.public_key_openssh
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Standard_LRS"
  }

  source_image_reference {
    publisher = "canonical"
    offer     = "ubuntu-26_04-lts"
    sku       = "server"
    version   = "latest"
  }

  custom_data = base64encode(templatefile("${path.module}/scripts/web.sh.tpl", {
    cloud = "Azure"
  }))
}
