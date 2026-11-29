variable "region" {
  description = "Tencent Cloud region of the firewall template."
  type        = string
}

variable "import_firewall_template_id" {
  description = "ID of the firewall template the prod-tencent workspace created before the network moved here. Set it once to import that template, and leave it null when the template was never created."
  type        = string
  default     = null
}
