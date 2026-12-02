provider "google" {
  project = var.gcp_project_id
  region  = var.region
}

provider "cloudflare" {}

provider "tailscale" {}
