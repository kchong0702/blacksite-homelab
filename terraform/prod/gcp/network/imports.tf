import {
  for_each = var.import_network ? ["blacksite"] : []

  to = module.network.google_compute_network.this
  id = "projects/${var.project_id}/global/networks/${each.value}"
}

import {
  for_each = var.import_network ? ["blacksite"] : []

  to = module.network.google_compute_subnetwork.this
  id = "projects/${var.project_id}/regions/${var.region}/subnetworks/${each.value}"
}
