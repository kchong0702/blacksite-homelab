module "network" {
  source = "../../../modules/gcp/network"

  name   = "blacksite"
  region = var.region
}
