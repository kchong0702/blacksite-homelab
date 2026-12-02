variable "hosts" {
  description = "VMs to run in this cloud, by tailnet hostname, with each one's Lighthouse bundle ID and the subdomains that point at it."
  type = map(object({
    bundle_id  = string
    subdomains = list(string)
  }))
}

variable "region" {
  description = "Tencent Cloud region for the VMs."
  type        = string
}

variable "blueprint_id" {
  description = "Ubuntu 24.04 pure-OS blueprint ID from `tccli lighthouse DescribeBlueprints`."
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
