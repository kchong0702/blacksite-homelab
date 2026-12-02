variable "gcp_project_id" {
  description = "GCP project that holds the network."
  type        = string
}

variable "region" {
  description = "GCP region for the provider and the subnet."
  type        = string
}
