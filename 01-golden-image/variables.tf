variable "environment"   { type = string  default = "prod" }
variable "location"      { type = string  default = "eastus" }
variable "tags"          { type = map(string)  default = {} }
variable "unique_suffix" {
  type        = string
  description = "3-6 lowercase letters or digits, makes the storage account name globally unique"
  validation {
    condition     = can(regex("^[a-z0-9]{3,6}$", var.unique_suffix))
    error_message = "unique_suffix must be 3-6 lowercase letters or digits."
  }
}
# ---- image identity in your gallery ---
variable "image_definition_name" { type = string  default = "win10-22h2-avd-g2" }
variable "image_identifier" {
  type = object({ publisher = string, offer = string, sku = string })
  default = { publisher = "CorpIT", offer = "AVD", sku = "Win10-22H2-MultiSession" }
}
# ---- marketplace source image (change these for Windows 11) ---
variable "source_image" {
  type = object({ publisher = string, offer = string, sku = string })
  default = {
    publisher = "MicrosoftWindowsDesktop"
    offer     = "windows-10"
    sku       = "win10-22h2-avd-g2"      # Win 11 example: offer windows-11, sku win11-24h2-avd
  }
}
variable "build_vm_size"         { type = string  default = "Standard_D4ds_v5" }
variable "build_timeout_minutes" { type = number  default = 180 }
variable "image_major_version"   { type = number  default = 1 }
variable "replication_regions"   { type = list(string)  default = [] }  # extra regions besides var.location
variable "replica_count"         { type = number  default = 1 }         # use 2 in production
variable "gallery_storage_type"  { type = string  default = "Standard_ZRS" } # Standard_LRS if no ZRS