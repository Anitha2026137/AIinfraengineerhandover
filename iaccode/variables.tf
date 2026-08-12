variable "resource_group_name" {
  description = "Name of the Azure resource group"
  type        = string
  default     = "rg-iaccode-demo"
}

variable "location" {
  description = "Azure region"
  type        = string
  default     = "eastus"
}

variable "vnet_name" {
  description = "Virtual network name"
  type        = string
  default     = "vnet-iaccode-demo"
}

variable "vnet_address_space" {
  description = "Address space for the virtual network"
  type        = list(string)
  default     = ["10.20.0.0/16"]
}

variable "subnet_name" {
  description = "Subnet name"
  type        = string
  default     = "snet-app"
}

variable "subnet_prefixes" {
  description = "Address prefixes for the subnet"
  type        = list(string)
  default     = ["10.20.1.0/24"]
}

variable "nsg_name" {
  description = "Network security group name"
  type        = string
  default     = "nsg-iaccode-demo"
}

variable "rdp_allowed_cidr" {
  description = "CIDR allowed to access RDP on the VM"
  type        = string
  default     = "0.0.0.0/0"
}

variable "public_ip_name" {
  description = "Public IP name for the load balancer"
  type        = string
  default     = "pip-lb-iaccode"
}

variable "load_balancer_name" {
  description = "Public load balancer name"
  type        = string
  default     = "lb-iaccode-public"
}

variable "vm_name" {
  description = "Windows VM name"
  type        = string
  default     = "vm-win-private-01"
}

variable "computer_name" {
  description = "Computer name for Windows OS (max 15 characters)"
  type        = string
  default     = "winprivvm01"
}

variable "vm_size" {
  description = "Azure VM size"
  type        = string
  default     = "Standard_B2s"
}

variable "admin_username" {
  description = "Admin username for the Windows VM"
  type        = string
  default     = "azureadmin"
}

variable "admin_password" {
  description = "Admin password for the Windows VM. Set via TF_VAR_admin_password environment variable."
  type        = string
  sensitive   = true
}
