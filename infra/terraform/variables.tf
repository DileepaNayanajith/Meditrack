variable "resource_group_name" {
  type        = string
  description = "Existing Azure resource group approved for the Meditrack demo."
}

variable "deployment_location" {
  type        = string
  default     = null
  description = "Azure region for the VM and network resources. Defaults to the existing resource group's location."
}

variable "vm_size" {
  type        = string
  default     = "Standard_B2s"
  description = "Select a size available in your region and within the approved budget."
}

variable "admin_username" {
  type    = string
  default = "meditrack"
}

variable "admin_ssh_public_key" {
  type        = string
  description = "Public SSH key for bootstrap and deployment. Keep the private key outside Terraform."
}

variable "ssh_source_cidrs" {
  type        = list(string)
  description = "Trusted source CIDRs for bootstrap and the Azure CD agent."
  validation {
    condition = length(var.ssh_source_cidrs) > 0 && alltrue([
      for cidr in var.ssh_source_cidrs : can(cidrnetmask(cidr)) && !endswith(cidr, "/0")
    ])
    error_message = "Supply specific IPv4 CIDRs for SSH."
  }
}

variable "demo_source_cidrs" {
  type        = list(string)
  description = "Trusted source CIDRs for viewing the demo app."
  validation {
    condition = length(var.demo_source_cidrs) > 0 && alltrue([
      for cidr in var.demo_source_cidrs : can(cidrnetmask(cidr)) && !endswith(cidr, "/0")
    ])
    error_message = "Supply specific IPv4 CIDRs for the demo frontend."
  }
}
