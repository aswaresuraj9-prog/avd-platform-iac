terraform {
  required_version = ">= 1.9.0"
  required_providers {
    azurerm = { source = "hashicorp/azurerm", version = "~> 4.10" }
    azapi   = { source = "Azure/azapi", version = "~> 2.0" }
  }
  backend "azurerm" {}
}
provider "azurerm" {
  features {}
  storage_use_azuread             = true   # data-plane calls (blobs) use Entra, not account keys
  resource_provider_registrations = "none" # providers were registered by hand in section 3.1
}
provider "azapi" {}