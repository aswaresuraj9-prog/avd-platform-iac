output "resource_group_name"    { value = azurerm_resource_group.image.name }
output "gallery_name"           { value = azurerm_shared_image_gallery.this.name }
output "image_definition_name"  { value = azurerm_shared_image.win10.name }
output "image_template_name"    { value = azapi_resource.image_template.name }
output "aib_identity_client_id" { value = azurerm_user_assigned_identity.aib.client_id }
output "software_storage"       { value = azurerm_storage_account.software.name }