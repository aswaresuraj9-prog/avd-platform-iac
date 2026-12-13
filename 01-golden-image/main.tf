data "azurerm_client_config" "current" {}
locals {
  rg_name       = "rg-avd-image-${var.environment}"
  gallery_name  = "gal_avd_${var.environment}"          # gallery names cannot contain hyphens
  identity_name = "id-aib-avd-${var.environment}"
  storage_name  = "stavdsw${var.environment}${var.unique_suffix}"
  template_name = "it-avd-win10-22h2-${var.environment}"
  regions       = distinct(concat([var.location], var.replication_regions))
  tags = merge({ workload = "avd-golden-image", environment = var.environment,
                 managed_by = "terraform" }, var.tags)
  # any change here replaces the Image Builder template, which triggers a rebuild in the pipeline
  build_hash = sha256(join("|", [
    filesha256("${path.module}/scripts/install-software.ps1"),
    filesha256("${path.module}/software/manifest.json"),
    var.source_image.sku, var.build_vm_size,
  ]))
}
resource "azurerm_resource_group" "image" {
  name     = local.rg_name
  location = var.location
  tags     = local.tags
}
# Identity that the build VM and the Image Builder service use. No secrets involved.
resource "azurerm_user_assigned_identity" "aib" {
  name                = local.identity_name
  resource_group_name = azurerm_resource_group.image.name
  location            = var.location
  tags                = local.tags
}
# Least-privilege role so Image Builder can publish into the gallery (scoped to this RG only)
resource "azurerm_role_definition" "aib_distribute" {
  name        = "AIB Image Distributor (${var.environment})"
  scope       = azurerm_resource_group.image.id
  description = "Allows Azure Image Builder to publish image versions to the gallery"
  permissions {
    actions = [
      "Microsoft.Compute/galleries/read",
      "Microsoft.Compute/galleries/images/read",
      "Microsoft.Compute/galleries/images/versions/read",
      "Microsoft.Compute/galleries/images/versions/write",
      "Microsoft.Compute/images/read",
      "Microsoft.Compute/images/write",
      "Microsoft.Compute/images/delete",
    ]
  }
  assignable_scopes = [azurerm_resource_group.image.id]
}
resource "azurerm_role_assignment" "aib_distribute" {
  scope              = azurerm_resource_group.image.id
  role_definition_id = azurerm_role_definition.aib_distribute.role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.aib.principal_id
  principal_type     = "ServicePrincipal"
}

#software

resource "azurerm_storage_account" "software" {
  name                            = local.storage_name
  resource_group_name             = azurerm_resource_group.image.name
  location                        = var.location
  account_tier                    = "Standard"
  account_replication_type        = "ZRS"
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = false     # Entra authentication only
  default_to_oauth_authentication = true
  blob_properties {
    versioning_enabled = true
    delete_retention_policy { days = 14 }
  }
  tags = local.tags
}
resource "azurerm_storage_container" "software" {
  name                  = "software"
  storage_account_name  = azurerm_storage_account.software.name
  container_access_type = "private"
}
# The build VM identity may only READ blobs
resource "azurerm_role_assignment" "aib_blob_reader" {
  scope                = azurerm_storage_account.software.id
  role_definition_name = "Storage Blob Data Reader"
  principal_id         = azurerm_user_assigned_identity.aib.principal_id
  principal_type       = "ServicePrincipal"
}
# Terraform owns the manifest and the install script. Installers (binaries) are uploaded separately.
resource "azurerm_storage_blob" "manifest" {
  name                   = "manifest.json"
  storage_account_name   = azurerm_storage_account.software.name
  storage_container_name = azurerm_storage_container.software.name
  type                   = "Block"
  source                 = "${path.module}/software/manifest.json"
  content_md5            = filemd5("${path.module}/software/manifest.json")
}
resource "azurerm_storage_blob" "install_script" {
  name                   = "install-software.ps1"
  storage_account_name   = azurerm_storage_account.software.name
  storage_container_name = azurerm_storage_container.software.name
  type                   = "Block"
  source                 = "${path.module}/scripts/install-software.ps1"
  content_md5            = filemd5("${path.module}/scripts/install-software.ps1")
}
#part c = imagebuilder
resource "azurerm_shared_image_gallery" "this" {
  name                = local.gallery_name
  resource_group_name = azurerm_resource_group.image.name
  location            = var.location
  description         = "AVD golden images (${var.environment})"
  tags                = local.tags
}
resource "azurerm_shared_image" "win10" {
  name                = var.image_definition_name
  gallery_name        = azurerm_shared_image_gallery.this.name
  resource_group_name = azurerm_resource_group.image.name
  location            = var.location
  os_type             = "Windows"
  hyper_v_generation  = "V2"                 # matches the *-g2 marketplace SKU
  identifier {
    publisher = var.image_identifier.publisher
    offer     = var.image_identifier.offer
    sku       = var.image_identifier.sku
  }
  tags = local.tags
}
locals {
  blob_url = "https://${azurerm_storage_account.software.name}.blob.core.windows.net/software"
  install_cmd = join(" ", [
    "powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\\buildartifacts\\install-software.ps1",
    "-StorageAccount '${azurerm_storage_account.software.name}'",
    "-Container 'software'",
    "-ClientId '${azurerm_user_assigned_identity.aib.client_id}'",
  ])
}
resource "azapi_resource" "image_template" {
  type                      = "Microsoft.VirtualMachineImages/imageTemplates@2024-02-01"
  name                      = local.template_name
  parent_id                 = azurerm_resource_group.image.id
  location                  = var.location
  tags                      = local.tags
  schema_validation_enabled = false   # the service validates the body itself; avoids stale local schemas
  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.aib.id]
  }
  replace_triggers_external_values = [local.build_hash]
  body = {
    properties = {
      buildTimeoutInMinutes = var.build_timeout_minutes
      vmProfile = {
        vmSize                 = var.build_vm_size
        osDiskSizeGB           = 127
        userAssignedIdentities = [azurerm_user_assigned_identity.aib.id]
      }
      source = {
        type      = "PlatformImage"
        publisher = var.source_image.publisher
        offer     = var.source_image.offer
        sku       = var.source_image.sku
        version   = "latest"
      }
      customize = [
        { type = "PowerShell", name = "PrepareFolder", runElevated = true, runAsSystem = true,
          inline = ["New-Item -ItemType Directory -Path C:\\buildartifacts -Force | Out-Null"] },
        { type = "File", name = "GetManifest", sourceUri = "${local.blob_url}/manifest.json",
          destination = "C:\\buildartifacts\\manifest.json" },
        { type = "File", name = "GetInstallScript", sourceUri = "${local.blob_url}/install-software.ps1",
          destination = "C:\\buildartifacts\\install-software.ps1" },
        { type = "PowerShell", name = "InstallSoftware", runElevated = true, runAsSystem = true,
          inline = [local.install_cmd] },
        { type = "WindowsRestart", name = "RestartAfterSoftware", restartTimeout = "10m" },
        { type = "WindowsUpdate", name = "InstallWindowsUpdates", searchCriteria = "IsInstalled=0",
          filters = ["exclude:$_.Title -like '*Preview*'", "include:$true"], updateLimit = 40 },
        { type = "WindowsRestart", name = "RestartAfterUpdates", restartTimeout = "10m" },
        { type = "PowerShell", name = "Cleanup", runElevated = true, runAsSystem = true,
          inline = ["Remove-Item -Path C:\\buildartifacts -Recurse -Force -ErrorAction SilentlyContinue"] },
      ]
      distribute = [{
        type           = "SharedImage"
         galleryImageId = azurerm_shared_image.win10.id
        runOutputName  = "ro-${var.image_definition_name}"
        artifactTags   = { source = "azure-image-builder", os = var.source_image.sku }
        versioning     = { scheme = "Latest", major = var.image_major_version }
        targetRegions = [for r in local.regions : {
          name = r, replicaCount = var.replica_count, storageAccountType = var.gallery_storage_type }]
      }]
    }
  }
  depends_on = [azurerm_role_assignment.aib_distribute, azurerm_role_assignment.aib_blob_reader,
                azurerm_storage_blob.manifest, azurerm_storage_blob.install_script]
}