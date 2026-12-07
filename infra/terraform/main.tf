terraform {
  required_version = ">= 1.6.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
  }
}

provider "azurerm" {
  features {}

  # The subscription owner registers Microsoft.Compute and Microsoft.Network.
  resource_provider_registrations = "none"
}

data "azurerm_resource_group" "deployment" {
  name = var.resource_group_name
}

locals {
  resource_group = data.azurerm_resource_group.deployment
  location       = coalesce(var.deployment_location, local.resource_group.location)
  name           = "meditrack-demo"
}

resource "azurerm_virtual_network" "deployment" {
  name                = "${local.name}-vnet"
  resource_group_name = local.resource_group.name
  location            = local.location
  address_space       = ["10.16.0.0/16"]
}

resource "azurerm_subnet" "deployment" {
  name                 = "app"
  resource_group_name  = local.resource_group.name
  virtual_network_name = azurerm_virtual_network.deployment.name
  address_prefixes     = ["10.16.1.0/24"]
}

resource "azurerm_network_security_group" "deployment" {
  name                = "${local.name}-nsg"
  resource_group_name = local.resource_group.name
  location            = local.location

  security_rule {
    name                       = "allow-admin-and-deploy-agent-ssh"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefixes    = var.ssh_source_cidrs
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "allow-demo-frontend"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "8081"
    source_address_prefixes    = var.demo_source_cidrs
    destination_address_prefix = "*"
  }
}

resource "azurerm_public_ip" "deployment" {
  name                = "${local.name}-ip"
  resource_group_name = local.resource_group.name
  location            = local.location
  allocation_method   = "Static"
  sku                 = "Standard"
}

resource "azurerm_network_interface" "deployment" {
  name                = "${local.name}-nic"
  resource_group_name = local.resource_group.name
  location            = local.location

  ip_configuration {
    name                          = "app"
    subnet_id                     = azurerm_subnet.deployment.id
    private_ip_address_allocation = "Dynamic"
    public_ip_address_id          = azurerm_public_ip.deployment.id
  }
}

resource "azurerm_network_interface_security_group_association" "deployment" {
  network_interface_id      = azurerm_network_interface.deployment.id
  network_security_group_id = azurerm_network_security_group.deployment.id
}

resource "azurerm_linux_virtual_machine" "deployment" {
  name                            = local.name
  resource_group_name             = local.resource_group.name
  location                        = local.location
  size                            = var.vm_size
  admin_username                  = var.admin_username
  disable_password_authentication = true
  network_interface_ids           = [azurerm_network_interface.deployment.id]

  admin_ssh_key {
    username   = var.admin_username
    public_key = var.admin_ssh_public_key
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Standard_LRS"
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }
}
