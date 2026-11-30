data "google_compute_subnetwork" "blacksite" {
  count = length(var.hosts) > 0 ? 1 : 0

  name   = "blacksite"
  region = var.region
}

resource "tailscale_tailnet_key" "host" {
  for_each = var.hosts

  reusable      = false
  preauthorized = true
  expiry        = 86400
  tags          = ["tag:server"]
}

module "cloud_init" {
  for_each = var.hosts

  source = "../../../modules/common/cloud-init"

  hostname           = each.key
  tailscale_auth_key = tailscale_tailnet_key.host[each.key].key
  tags               = ["tag:server"]
}

module "compute" {
  for_each = var.hosts

  source = "../../../modules/gcp/compute"

  name          = each.key
  machine_type  = { small = "e2-small", medium = "e2-medium" }[each.value.size]
  zone          = var.zone
  subnetwork_id = data.google_compute_subnetwork.blacksite[0].id
  user_data     = module.cloud_init[each.key].rendered
}

module "dns" {
  for_each = var.hosts

  source = "../../../modules/cloudflare/dns"

  tailnet_host = each.key
  zone_id      = var.zone_id
  records      = [for subdomain in each.value.subdomains : "${subdomain}.${var.domain}"]

  depends_on = [module.compute]
}
