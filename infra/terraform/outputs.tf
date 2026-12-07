output "deployment_host" {
  value = azurerm_public_ip.deployment.ip_address
}

output "deployment_user" {
  value = var.admin_username
}

output "demo_url" {
  value = "http://${azurerm_public_ip.deployment.ip_address}:8081"
}
