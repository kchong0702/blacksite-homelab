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

variable "import_dns_record_ids" {
  description = "Cloudflare record ID of the apex and www CNAME records the prod-cloudflare workspace created, by hostname. Used once to import them."
  type        = map(string)
}

variable "import_pages_deploy_token_id" {
  description = "ID of the renderverse-pages-deploy API token the prod-cloudflare workspace created. Used once to import it."
  type        = string
}
