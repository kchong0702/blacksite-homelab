variable "project_id" {
  description = "GCP project that holds the network."
  type        = string
}

variable "region" {
  description = "GCP region for the provider and the subnet."
  type        = string
}

variable "import_network" {
  description = "Import the blacksite VPC and subnet the prod-gcp workspace created before the network moved here. Set it once, and only when they exist."
  type        = bool
  default     = false
}
