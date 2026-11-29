variable "region" {
  description = "AWS region of the network."
  type        = string
}

variable "import_security_group_id" {
  description = "ID of the security group the prod-aws workspace created before the network moved here. Set it once to import that group, and leave it null when the group was never created."
  type        = string
  default     = null
}
