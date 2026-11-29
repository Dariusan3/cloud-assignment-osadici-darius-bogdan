output "resource_group" {
  value = azurerm_resource_group.rg.name
}

output "api_url" {
  value = "https://${azurerm_container_app.api.ingress[0].fqdn}"
}

output "web_url" {
  value = azurerm_storage_account.web.primary_web_endpoint
}

output "storage_account" {
  value = azurerm_storage_account.web.name
}

output "postgres_host" {
  value = azurerm_postgresql_flexible_server.db.fqdn
}

output "aks_name" {
  value = var.create_aks ? azurerm_kubernetes_cluster.aks[0].name : null
}
