locals {
  pages_project = "renderverse"
}

module "pages" {
  source = "../../../../modules/cloudflare/pages"

  account_id = var.account_id
  zone_id    = var.zone_id
  name       = local.pages_project
  domains    = [var.domain, "www.${var.domain}"]
}
