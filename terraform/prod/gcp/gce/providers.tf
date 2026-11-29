provider "google" {
  project = var.project_id
  region  = var.region
}

provider "cloudflare" {}

provider "tailscale" {}

provider "tfe" {}
