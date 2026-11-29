variable "domain" {
  description = "Apex domain of the zone, served by the Pages project with its www subdomain."
  type        = string
  default     = "kelvinchong.dev"
}

variable "account_id" {
  description = "Cloudflare account ID."
  type        = string
}

variable "zone_id" {
  description = "ID of the zone for domain."
  type        = string
}
