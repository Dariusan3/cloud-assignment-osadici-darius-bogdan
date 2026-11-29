variable "suffix" {
  description = "Short unique lowercase suffix for resource names (e.g. dar42)"
  type        = string
}

variable "location" {
  description = "Azure region (student subscriptions only allow some of them)"
  type        = string
  default     = "spaincentral"
}

variable "pg_admin_password" {
  description = "Postgres admin password. Pass it with TF_VAR_pg_admin_password, never write it in a file in git."
  type        = string
  sensitive   = true
}

variable "dockerhub_user" {
  description = "Docker Hub user that owns the notes-api image"
  type        = string
}

variable "image_tag" {
  description = "notes-api image tag used on the first deploy (CI changes it later)"
  type        = string
  default     = "1.0"
}

variable "create_aks" {
  description = "Also create a small AKS cluster for the API on Kubernetes (costs money while it runs)"
  type        = bool
  default     = false
}

variable "aks_vm_size" {
  description = "Node size for AKS (2 vCPU; B-series is not offered to student subscriptions in spaincentral)"
  type        = string
  default     = "Standard_D2s_v4"
}
