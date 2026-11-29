import {
  for_each = var.import_security_group_id == null ? [] : [var.import_security_group_id]

  to = module.network.aws_security_group.this
  id = each.value
}
