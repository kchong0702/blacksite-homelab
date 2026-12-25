module "alerting" {
  source = "../../modules/grafana/alerting"

  discord_webhook_url = var.discord_webhook_url
}
