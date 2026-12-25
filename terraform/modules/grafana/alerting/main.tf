locals {
  non_data_filesystems = "tmpfs|overlay|squashfs|devtmpfs|nsfs|erofs"

  rules = {
    vm_down = {
      name      = "VM down"
      expr      = "absent_over_time(system_memory_usage_bytes{state=\"used\"}[5m])"
      threshold = 0
      for       = "0s"
      summary   = "The VM has sent no host metrics for 5 minutes."
    }
    container_down = {
      name      = "Container down"
      expr      = "(group by (app) (last_over_time(container_uptime_seconds[1d])) unless group by (app) (container_uptime_seconds)) and on () group(system_memory_usage_bytes)"
      threshold = 0
      for       = "2m"
      summary   = "{{ $labels.app }} ran in the last day and has no running container."
    }
    container_restarting = {
      name      = "Container restarting"
      expr      = "sum by (app) (max_over_time(container_restarts_total[15m]) - min_over_time(container_restarts_total[15m])) > 2 or sum by (app) (resets(container_uptime_seconds[15m]))"
      threshold = 2
      for       = "0s"
      summary   = "{{ $labels.app }} restarted 3 or more times in 15 minutes."
    }
    container_unhealthy = {
      name      = "Container unhealthy"
      expr      = "max by (app) (container_state_health_status{container_state_health_state=\"unhealthy\"})"
      threshold = 0
      for       = "5m"
      summary   = "{{ $labels.app }} has been unhealthy for 5 minutes."
    }
    disk_full = {
      name      = "Disk over 85%"
      expr      = "max by (mountpoint) (system_filesystem_utilization_ratio{type!~\"${local.non_data_filesystems}\"})"
      threshold = 0.85
      for       = "0s"
      summary   = "{{ $labels.mountpoint }} is over 85% full."
    }
    memory_high = {
      name      = "Memory over 90%"
      expr      = "system_memory_utilization_ratio{state=\"used\"}"
      threshold = 0.9
      for       = "10m"
      summary   = "Memory use has been over 90% for 10 minutes."
    }
  }
}

resource "grafana_folder" "this" {
  title = "Blacksite alerts"
}

resource "grafana_contact_point" "discord" {
  name = "discord"

  discord {
    url = var.discord_webhook_url
  }
}

resource "grafana_notification_policy" "this" {
  contact_point = grafana_contact_point.discord.name
  group_by      = ["alertname"]
}

resource "grafana_rule_group" "this" {
  name             = "blacksite"
  folder_uid       = grafana_folder.this.uid
  interval_seconds = 60

  dynamic "rule" {
    for_each = local.rules

    content {
      name           = rule.value.name
      condition      = "B"
      for            = rule.value.for
      no_data_state  = "OK"
      exec_err_state = "Error"

      annotations = {
        summary = rule.value.summary
      }

      data {
        ref_id = "A"

        relative_time_range {
          from = 600
          to   = 0
        }

        datasource_uid = var.prometheus_datasource_uid
        model = jsonencode({
          refId   = "A"
          expr    = rule.value.expr
          instant = true
        })
      }

      data {
        ref_id = "B"

        relative_time_range {
          from = 600
          to   = 0
        }

        datasource_uid = "__expr__"
        model = jsonencode({
          refId      = "B"
          type       = "threshold"
          expression = "A"
          conditions = [{
            evaluator = {
              type   = "gt"
              params = [rule.value.threshold]
            }
          }]
        })
      }
    }
  }
}
