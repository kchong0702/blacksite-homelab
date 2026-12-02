variable "hosts" {
  description = "VMs to run in this cloud, by tailnet hostname, with each one's Compute Engine machine type and the subdomains that point at it."
  type = map(object({
    machine_type = string
    subdomains   = list(string)
  }))
}

variable "gcp_project_id" {
  description = "GCP project that holds the VMs."
  type        = string
}

variable "region" {
  description = "GCP region for the provider."
  type        = string
}

variable "zone" {
  description = "GCP zone for the VMs."
  type        = string
}

variable "domain" {
  description = "Apex domain the host subdomains sit under."
  type        = string
  default     = "kelvinchong.dev"
}

variable "zone_id" {
  description = "ID of the Cloudflare zone for domain."
  type        = string
}
