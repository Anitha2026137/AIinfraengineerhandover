output "resource_group_name" {
  description = "Created resource group name"
  value       = azurerm_resource_group.rg.name
}

output "load_balancer_public_ip" {
  description = "Public IP address of the load balancer"
  value       = azurerm_public_ip.lb_pip.ip_address
}

output "vm_private_ip" {
  description = "Private IP of the Windows VM"
  value       = azurerm_network_interface.vm_nic.private_ip_address
}
