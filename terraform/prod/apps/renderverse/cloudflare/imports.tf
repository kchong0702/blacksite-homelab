import {
  to = module.pages.cloudflare_pages_project.this
  id = "${var.account_id}/${local.pages_project}"
}

import {
  for_each = toset([var.domain, "www.${var.domain}"])

  to = module.pages.cloudflare_pages_domain.this[each.key]
  id = "${var.account_id}/${local.pages_project}/${each.key}"
}

import {
  for_each = var.import_dns_record_ids

  to = module.pages.cloudflare_dns_record.this[each.key]
  id = "${var.zone_id}/${each.value}"
}

import {
  to = cloudflare_api_token.pages_deploy
  id = var.import_pages_deploy_token_id
}
