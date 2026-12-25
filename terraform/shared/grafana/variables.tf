variable "discord_webhook_url" {
  description = "Webhook URL of the Discord channel that receives the alerts."
  type        = string
  sensitive   = true
}
