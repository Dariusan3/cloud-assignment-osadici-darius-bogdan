# Same 3 services as scripts/deploy-azure.sh, but declared as code:
# managed Postgres + API on Container Apps + static website for the frontend (+ optional AKS).

locals {
  name   = "notes-${var.suffix}"
  image  = "docker.io/${var.dockerhub_user}/notes-api:${var.image_tag}"
  db_url = "postgres://notesadmin:${urlencode(var.pg_admin_password)}@${azurerm_postgresql_flexible_server.db.fqdn}:5432/notes"
  # The browser's origin is the static website URL without the trailing slash.
  web_origin = trimsuffix(azurerm_storage_account.web.primary_web_endpoint, "/")
}

resource "azurerm_resource_group" "rg" {
  name     = "rg-${local.name}"
  location = var.location
}

# ---------- Managed resource: PostgreSQL Flexible Server ----------
resource "azurerm_postgresql_flexible_server" "db" {
  name                          = "pg-${local.name}"
  resource_group_name           = azurerm_resource_group.rg.name
  location                      = azurerm_resource_group.rg.location
  version                       = "16"
  administrator_login           = "notesadmin"
  administrator_password        = var.pg_admin_password
  sku_name                      = "B_Standard_B1ms" # burstable = cheapest
  storage_mb                    = 32768
  public_network_access_enabled = true

  # Azure picks the zone on create; don't try to move it on the next apply.
  lifecycle {
    ignore_changes = [zone]
  }
}

resource "azurerm_postgresql_flexible_server_database" "notes" {
  name      = "notes"
  server_id = azurerm_postgresql_flexible_server.db.id
  charset   = "UTF8"
  collation = "en_US.utf8"
}

# 0.0.0.0 - 0.0.0.0 is Azure's special rule for "allow Azure services only" (Container Apps, AKS).
resource "azurerm_postgresql_flexible_server_firewall_rule" "azure_services" {
  name             = "allow-azure-services"
  server_id        = azurerm_postgresql_flexible_server.db.id
  start_ip_address = "0.0.0.0"
  end_ip_address   = "0.0.0.0"
}

# ---------- Frontend: Blob Storage static website ----------
resource "azurerm_storage_account" "web" {
  name                     = "stnotes${var.suffix}"
  resource_group_name      = azurerm_resource_group.rg.name
  location                 = azurerm_resource_group.rg.location
  account_tier             = "Standard"
  account_replication_type = "LRS"
}

resource "azurerm_storage_account_static_website" "web" {
  storage_account_id = azurerm_storage_account.web.id
  index_document     = "index.html"
  error_404_document = "index.html"
}

# ---------- API: Azure Container Apps ----------
resource "azurerm_log_analytics_workspace" "logs" {
  name                = "log-${local.name}"
  resource_group_name = azurerm_resource_group.rg.name
  location            = azurerm_resource_group.rg.location
  sku                 = "PerGB2018"
  retention_in_days   = 30
}

resource "azurerm_container_app_environment" "env" {
  name                       = "cae-${local.name}"
  resource_group_name        = azurerm_resource_group.rg.name
  location                   = azurerm_resource_group.rg.location
  log_analytics_workspace_id = azurerm_log_analytics_workspace.logs.id

  workload_profile {
    name                  = "Consumption" # serverless: pay only while requests are handled
    workload_profile_type = "Consumption"
  }
}

resource "azurerm_container_app" "api" {
  name                         = "notes-api"
  resource_group_name          = azurerm_resource_group.rg.name
  container_app_environment_id = azurerm_container_app_environment.env.id
  revision_mode                = "Single"
  workload_profile_name        = "Consumption"

  # The connection string (with the password) is a Container Apps secret, not a plain env var.
  secret {
    name  = "db-url"
    value = local.db_url
  }

  ingress {
    external_enabled = true
    target_port      = 8080
    transport        = "http"
    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
  }

  template {
    min_replicas = 0 # scale to zero when nobody uses it
    max_replicas = 3

    # Add a replica when one has more than 10 requests at the same time.
    http_scale_rule {
      name                = "http-scaler"
      concurrent_requests = "10"
    }

    container {
      name   = "notes-api"
      image  = local.image
      cpu    = 0.25
      memory = "0.5Gi"

      env {
        name        = "DB_URL"
        secret_name = "db-url"
      }
      env {
        name  = "DB_SSL"
        value = "true"
      }
      env {
        name  = "CORS_ORIGIN"
        value = local.web_origin
      }
      env {
        name  = "APP_MESSAGE"
        value = "Hello from Azure Container Apps"
      }
      env {
        name  = "APP_VERSION"
        value = var.image_tag
      }
    }
  }

  lifecycle {
    ignore_changes = [
      # CI deploys new images with "az containerapp update"; Terraform should not roll them back.
      template[0].container[0].image,
      template[0].container[0].env,
      # Azure doesn't report these defaults back, so they would show as a change on every plan.
      ingress[0].traffic_weight,
      template[0].cooldown_period_in_seconds,
      template[0].polling_interval_in_seconds,
    ]
  }
}

# ---------- Optional: AKS cluster for the API on Kubernetes (k8s/ folder) ----------
resource "azurerm_kubernetes_cluster" "aks" {
  count               = var.create_aks ? 1 : 0
  name                = "aks-${local.name}"
  resource_group_name = azurerm_resource_group.rg.name
  location            = azurerm_resource_group.rg.location
  dns_prefix          = "aks-${local.name}"
  sku_tier            = "Free"

  default_node_pool {
    name       = "system"
    node_count = 1
    vm_size    = var.aks_vm_size

    upgrade_settings {
      max_surge = "10%" # Azure default, written down so plan shows no changes
    }
  }

  identity {
    type = "SystemAssigned"
  }
}
