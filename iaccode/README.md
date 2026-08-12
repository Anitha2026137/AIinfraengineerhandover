# Azure Terraform - Private Windows VM Behind Public Load Balancer

This Terraform stack creates:
- Resource Group
- Virtual Network and Subnet
- Network Security Group associated to Subnet
- Public IP + Public Azure Load Balancer
- Private Windows VM (no public IP) attached to LB backend pool

## Prerequisites
- Terraform >= 1.5
- Azure CLI logged in (`az login`)

## Secure Password Input (No Hardcoding)
Set the VM admin password as an environment variable before running Terraform:

PowerShell:

```powershell
$env:TF_VAR_admin_password = "YourStrongPasswordHere!123"
```

You can also override other variables similarly, for example:

```powershell
$env:TF_VAR_admin_username = "azureadmin"
$env:TF_VAR_resource_group_name = "rg-iaccode-demo"
```

## Deploy

```powershell
terraform init
terraform plan
terraform apply -auto-approve
```

## Notes
- RDP is exposed through the load balancer on port 3389 by default.
- Restrict `rdp_allowed_cidr` to your office/public IP for better security.
