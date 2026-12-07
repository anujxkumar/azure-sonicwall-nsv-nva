variable "subscription_id" {
  type = string
}

variable "location" {
  type    = string
  default = "eastus"
}

variable "vm_size" {
  type        = string
  default     = "Standard_D4s_v5"
  description = "Use a size SonicWall supports for your NSv model."
}

variable "admin_username" {
  type    = string
  default = "nsvadmin"
}

variable "admin_password" {
  type      = string
  sensitive = true
}

variable "admin_source_cidr" {
  type = string
}

# No defaults on purpose: run 'az vm image list --publisher sonicwall --all -o table' and paste the values.
variable "image_publisher" {
  type = string
}
variable "image_offer" {
  type = string
}
variable "image_sku" {
  type = string
}
variable "image_version" {
  type    = string
  default = "latest"
}
