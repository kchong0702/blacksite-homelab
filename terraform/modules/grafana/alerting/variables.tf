variable "discord_webhook_url" {
  description = "Webhook URL of the Discord channel that receives the alerts."
  type        = string
  sensitive   = true
}

variable "prometheus_datasource_uid" {
  description = "UID of the Prometheus data source the alert rules query. Grafana Cloud names its metrics data source grafanacloud-prom."
  type        = string
  default     = "grafanacloud-prom"
}
