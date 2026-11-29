import {
  for_each = var.import_firewall_template_id == null ? [] : [var.import_firewall_template_id]

  to = module.network.tencentcloud_lighthouse_firewall_template.this
  id = each.value
}
