variable "hosts" {
  description = "VMs to run in this cloud, by tailnet hostname, with each one's EC2 instance type and the subdomains that point at it."
  type = map(object({
    instance_type = string
    subdomains    = list(string)
  }))
}

variable "region" {
  description = "AWS region for the VMs."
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
