removed {
  from = module.pages

  lifecycle {
    destroy = false
  }
}

removed {
  from = cloudflare_api_token.pages_deploy

  lifecycle {
    destroy = false
  }
}
