output "firewall_template_id" {
  description = "Firewall template the instance is created with."
  value       = module.network.firewall_template_id
}
