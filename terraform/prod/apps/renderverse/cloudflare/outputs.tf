output "pages_project_name" {
  description = "Name of the Pages project the renderverse SPA deploys to."
  value       = local.pages_project
}

output "pages_deploy_token" {
  description = "API token that can only deploy to Cloudflare Pages, which the Deploy app workflow uses. Empty for a token Terraform imported rather than created."
  value       = cloudflare_api_token.pages_deploy.value
  sensitive   = true
}
