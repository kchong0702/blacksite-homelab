locals {
  pages_project = "renderverse"
}

data "cloudflare_api_token_permission_groups_list" "pages_write" {
  name  = "Pages%20Write"
  scope = "com.cloudflare.api.account"
}

module "pages" {
  source = "../../../../modules/cloudflare/pages"

  account_id = var.account_id
  zone_id    = var.zone_id
  name       = local.pages_project
  domains    = [var.domain, "www.${var.domain}"]
}

resource "cloudflare_api_token" "pages_deploy" {
  name = "renderverse-pages-deploy"

  policies = [{
    effect            = "allow"
    permission_groups = [{ id = data.cloudflare_api_token_permission_groups_list.pages_write.result[0].id }]
    resources         = jsonencode({ "com.cloudflare.api.account.${var.account_id}" = "*" })
  }]
}
