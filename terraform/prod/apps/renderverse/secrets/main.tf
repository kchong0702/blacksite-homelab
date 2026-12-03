data "cloudflare_api_token_permission_groups_list" "r2_object_write" {
  name = "Workers%20R2%20Storage%20Bucket%20Item%20Write"
}

data "cloudflare_api_token_permission_groups_list" "pages_write" {
  name  = "Pages%20Write"
  scope = "com.cloudflare.api.account"
}

resource "cloudflare_api_token" "pages_deploy" {
  name = "renderverse-pages-deploy"

  policies = [{
    effect            = "allow"
    permission_groups = [{ id = data.cloudflare_api_token_permission_groups_list.pages_write.result[0].id }]
    resources         = jsonencode({ "com.cloudflare.api.account.${var.account_id}" = "*" })
  }]
}

resource "cloudflare_api_token" "ops_api" {
  name = "r2-ops-api"
  policies = [{
    effect            = "allow"
    permission_groups = [{ id = data.cloudflare_api_token_permission_groups_list.r2_object_write.result[0].id }]
    resources = jsonencode({
      "com.cloudflare.edge.r2.bucket.${var.account_id}_default_portfolio" = "*"
      "com.cloudflare.edge.r2.bucket.${var.account_id}_default_uploads"   = "*"
    })
  }]
}

resource "random_bytes" "ops_api_auth_secret_key" {
  length = 32
}

resource "random_bytes" "ops_api_google_encryption_key" {
  length = 32
}

resource "random_bytes" "ops_api_jsearch_encryption_key" {
  length = 32
}

resource "github_actions_environment_secret" "renderverse" {
  for_each = {
    CLOUDFLARE_ACCOUNT_ID                  = var.account_id
    CLOUDFLARE_PAGES_TOKEN                 = cloudflare_api_token.pages_deploy.value
    OPS_API_STORAGE__R2__ACCOUNT_ID        = var.account_id
    OPS_API_STORAGE__R2__ACCESS_KEY_ID     = cloudflare_api_token.ops_api.id
    OPS_API_STORAGE__R2__SECRET_ACCESS_KEY = sha256(cloudflare_api_token.ops_api.value)
    OPS_API_AUTH__SECRET_KEY               = random_bytes.ops_api_auth_secret_key.hex
    OPS_API_GOOGLE__ENCRYPTION_KEY         = replace(replace(random_bytes.ops_api_google_encryption_key.base64, "+", "-"), "/", "_")
    OPS_API_JSEARCH__ENCRYPTION_KEY        = replace(replace(random_bytes.ops_api_jsearch_encryption_key.base64, "+", "-"), "/", "_")
  }

  repository  = var.github_repository
  environment = var.github_environment
  secret_name = each.key
  value       = each.value
}
