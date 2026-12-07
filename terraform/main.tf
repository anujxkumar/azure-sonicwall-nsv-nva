resource "azurerm_resource_group" "rg" {
  name     = "rg-hub-sonicwall"
  location = var.location
}

resource "azurerm_virtual_network" "hub" {
  name                = "vnet-hub-nsv"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
  address_space       = ["10.210.0.0/16"]
}

resource "azurerm_subnet" "wan" {
  name                 = "snet-wan"
  resource_group_name  = azurerm_resource_group.rg.name
  virtual_network_name = azurerm_virtual_network.hub.name
  address_prefixes     = ["10.210.1.0/24"]
}

resource "azurerm_subnet" "lan" {
  name                 = "snet-lan"
  resource_group_name  = azurerm_resource_group.rg.name
  virtual_network_name = azurerm_virtual_network.hub.name
  address_prefixes     = ["10.210.2.0/24"]
}

resource "azurerm_network_security_group" "wan" {
  name                = "nsg-nsv-wan"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name

  security_rule {
    name                       = "allow-ipsec"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Udp"
    source_port_range          = "*"
    destination_port_ranges    = ["500", "4500"]
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "allow-admin"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_ranges    = ["443", "22"]
    source_address_prefix      = var.admin_source_cidr
    destination_address_prefix = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "wan" {
  subnet_id                 = azurerm_subnet.wan.id
  network_security_group_id = azurerm_network_security_group.wan.id
}

resource "azurerm_public_ip" "nsv" {
  name                = "pip-nsv"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
  allocation_method   = "Static"
  sku                 = "Standard"
}

# NIC order matters: first NIC = WAN, second = LAN (confirm the mapping in the NSv Azure guide)
resource "azurerm_network_interface" "wan" {
  name                  = "nic-nsv-wan"
  location              = azurerm_resource_group.rg.location
  resource_group_name   = azurerm_resource_group.rg.name
  ip_forwarding_enabled = true

  ip_configuration {
    name                          = "ipconfig1"
    subnet_id                     = azurerm_subnet.wan.id
    private_ip_address_allocation = "Static"
    private_ip_address            = "10.210.1.4"
    public_ip_address_id          = azurerm_public_ip.nsv.id
  }
}

resource "azurerm_network_interface" "lan" {
  name                  = "nic-nsv-lan"
  location              = azurerm_resource_group.rg.location
  resource_group_name   = azurerm_resource_group.rg.name
  ip_forwarding_enabled = true

  ip_configuration {
    name                          = "ipconfig1"
    subnet_id                     = azurerm_subnet.lan.id
    private_ip_address_allocation = "Static"
    private_ip_address            = "10.210.2.4"
  }
}

resource "azurerm_linux_virtual_machine" "nsv" {
  name                            = "vm-nsv-01"
  location                        = azurerm_resource_group.rg.location
  resource_group_name             = azurerm_resource_group.rg.name
  size                            = var.vm_size
  admin_username                  = var.admin_username
  admin_password                  = var.admin_password
  disable_password_authentication = false
  network_interface_ids           = [azurerm_network_interface.wan.id, azurerm_network_interface.lan.id]

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Premium_LRS"
  }

  source_image_reference {
    publisher = var.image_publisher
    offer     = var.image_offer
    sku       = var.image_sku
    version   = var.image_version
  }

  plan {
    publisher = var.image_publisher
    product   = var.image_offer
    name      = var.image_sku
  }
}

resource "azurerm_route_table" "spokes" {
  name                          = "rt-spokes-via-nsv"
  location                      = azurerm_resource_group.rg.location
  resource_group_name           = azurerm_resource_group.rg.name
  bgp_route_propagation_enabled = false

  route {
    name                   = "default-to-nsv"
    address_prefix         = "0.0.0.0/0"
    next_hop_type          = "VirtualAppliance"
    next_hop_in_ip_address = "10.210.2.4"
  }
}

output "nsv_public_ip" {
  value = azurerm_public_ip.nsv.ip_address
}

output "spoke_route_table_id" {
  value = azurerm_route_table.spokes.id
}
