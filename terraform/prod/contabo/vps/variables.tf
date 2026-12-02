variable "hosts" {
  description = "VMs to run in this cloud, by tailnet hostname, with each one's Contabo product ID and the subdomains that point at it."
  type = map(object({
    product_id = string
    subdomains = list(string)
  }))
}

variable "image_id" {
  description = "Ubuntu 24.04 image id from `cntb get images`."
  type        = string
}

variable "region" {
  description = "Contabo region for the VMs."
  type        = string
  default     = "EU"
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
