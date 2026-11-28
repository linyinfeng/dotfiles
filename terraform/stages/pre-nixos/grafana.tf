provider "grafana" {
  alias                     = "cloud"
  cloud_access_policy_token = data.sops_file.terraform.data["grafana.token"]
}
resource "grafana_cloud_stack" "yinfeng" {
  provider    = grafana.cloud
  name        = "yinfeng.grafana.net"
  slug        = "yinfeng"
  region_slug = "prod-us-east-0"
}
resource "grafana_cloud_access_policy" "logging" {
  provider = grafana.cloud

  region       = grafana_cloud_stack.yinfeng.region_slug
  name         = "logging"
  display_name = "logging"

  scopes = ["metrics:write", "logs:write", "traces:write"]
  realm {
    type       = "org"
    identifier = grafana_cloud_stack.yinfeng.org_id
  }
}
resource "grafana_cloud_access_policy_token" "logging" {
  provider = grafana.cloud

  region           = grafana_cloud_stack.yinfeng.region_slug
  access_policy_id = grafana_cloud_access_policy.logging.policy_id
  name             = "logging"
  display_name     = "Logging Token"
}
output "loki_username" {
  value     = tostring(grafana_cloud_stack.yinfeng.logs_user_id)
  sensitive = false
}
output "loki_host" {
  value     = regex("^(\\w+)://(.*)$", grafana_cloud_stack.yinfeng.logs_url)[1]
  sensitive = false
}
output "loki_password" {
  value     = grafana_cloud_access_policy_token.logging.token
  sensitive = true
}

provider "grafana" {
  url  = "https://yinfeng.grafana.net"
  auth = data.sops_file.terraform.data["grafana.stack-token"]
}

resource "grafana_cloud_plugin_installation" "victorialogs" {
  provider   = grafana.cloud
  stack_slug = grafana_cloud_stack.yinfeng.slug
  slug       = "victoriametrics-logs-datasource"
}

resource "grafana_data_source" "victoriametrics" {
  type = "prometheus"
  name = "VictoriaMetrics"
  uid  = "victoriametrics"
  url  = "https://victoriametrics.${cloudflare_zone.com_li7g.name}"

  http_headers = {
    Authorization = "Bearer ${random_password.victoriametrics_read_token.result}"
  }

  json_data_encoded = jsonencode({
    httpMethod     = "POST"
    prometheusType = "Prometheus"
    timeInterval   = "60s"
  })
}

resource "grafana_data_source" "victorialogs" {
  type = "victoriametrics-logs-datasource"
  name = "VictoriaLogs"
  uid  = "victorialogs"
  url  = "https://victorialogs.${cloudflare_zone.com_li7g.name}"

  http_headers = {
    Authorization = "Bearer ${random_password.victorialogs_read_token.result}"
  }

  depends_on = [grafana_cloud_plugin_installation.victorialogs]
}

resource "grafana_folder" "monitoring" {
  title = "Monitoring (Grafana Cloud)"
}
resource "grafana_folder" "infrastructure" {
  title = "Infrastructure"
}
resource "grafana_folder" "services" {
  title = "Services"
}
resource "grafana_folder" "application" {
  title = "Application"
}

locals {
  # Grafana Cloud provisions the stack's own Prometheus datasource (self-monitoring only)
  grafana_cloud_prom_uid = "grafanacloud-prom"
  victoriametrics_uid    = grafana_data_source.victoriametrics.uid

  # Official upstream dashboards with minimal adaptations:
  # - VictoriaMetrics/VictoriaMetrics@v1.156.0: dashboards/victoriametrics.json, dashboards/vmauth.json
  # - VictoriaMetrics/VictoriaLogs@v1.54.0: dashboards/victorialogs.json
  vm_stack_dashboards = {
    victoriametrics = "${path.module}/../../grafana/dashboards/victoriametrics.json"
    victorialogs    = "${path.module}/../../grafana/dashboards/victorialogs.json"
    vmauth          = "${path.module}/../../grafana/dashboards/vmauth.json"
  }
}

resource "grafana_dashboard" "monitoring_cloud" {
  for_each = local.vm_stack_dashboards
  folder   = grafana_folder.monitoring.uid
  config_json = jsonencode(merge(
    jsondecode(replace(file(each.value), "__DS_UID__", local.grafana_cloud_prom_uid)),
    { uid = "${each.key}-cloud" }
  ))
}

resource "grafana_dashboard" "http_response" {
  config_json = file("${path.module}/../../grafana/dashboards/http-response.json")
  folder      = grafana_folder.infrastructure.uid
  depends_on  = [grafana_data_source.victoriametrics]
}
resource "grafana_dashboard" "system" {
  config_json = file("${path.module}/../../grafana/dashboards/system.json")
  folder      = grafana_folder.infrastructure.uid
  depends_on  = [grafana_data_source.victoriametrics]
}
# The upstream dashboard (garage/script/telemetry/grafana-garage-dashboard-prometheus.json),
# fed by native Prometheus scraping and remote_write.
resource "grafana_dashboard" "garage" {
  config_json = file("${path.module}/../../grafana/dashboards/garage.json")
  folder      = grafana_folder.services.uid
  depends_on  = [grafana_data_source.victoriametrics]
}
resource "grafana_dashboard" "services_vm_stack" {
  for_each = local.vm_stack_dashboards
  folder   = grafana_folder.services.uid
  config_json = jsonencode(merge(
    jsondecode(replace(file(each.value), "__DS_UID__", local.victoriametrics_uid)),
    { uid = each.key }
  ))
}
# resource "grafana_dashboard" "minecraft" {
#   config_json = file("${path.module}/../../grafana/dashboards/minecraft.json")
#   folder      = grafana_folder.application.uid
# }

resource "grafana_rule_group" "monitoring" {
  name             = "Monitoring Stack Rules"
  folder_uid       = grafana_folder.monitoring.uid
  interval_seconds = 60

  rule {
    name           = "Monitoring Stack Down"
    for            = "5m"
    condition      = "Threshold"
    no_data_state  = "Alerting"
    exec_err_state = "Error"
    annotations    = {}
    labels         = {}
    is_paused      = false

    data {
      ref_id = "Query"

      relative_time_range {
        from = 300
        to   = 0
      }

      datasource_uid = local.grafana_cloud_prom_uid
      model = jsonencode({
        datasource = {
          type = "prometheus"
          uid  = local.grafana_cloud_prom_uid
        }
        editorMode = "code"
        expr       = "3 - (count(vm_app_uptime_seconds{job=~\"victoriametrics|victorialogs|vmauth\"}) or vector(0))"
        instant    = true
        range      = false
        refId      = "Query"
      })
    }

    data {
      ref_id = "Value"

      relative_time_range {
        from = 300
        to   = 0
      }

      datasource_uid = "__expr__"
      model = jsonencode({
        datasource = {
          name = "Expression"
          type = "__expr__"
          uid  = "__expr__"
        }
        expression = "Query"
        reducer    = "last"
        refId      = "Value"
        type       = "reduce"
      })
    }

    data {
      ref_id = "Threshold"

      relative_time_range {
        from = 300
        to   = 0
      }

      datasource_uid = "__expr__"
      model = jsonencode({
        conditions = [
          {
            evaluator = {
              params = [0]
              type   = "gt"
            }
          },
        ]
        datasource = {
          name = "Expression"
          type = "__expr__"
          uid  = "__expr__"
        }
        expression = "Value"
        refId      = "Threshold"
        type       = "threshold"
      })
    }
  }
}

resource "grafana_rule_group" "infrastructure" {
  name             = "Infrastructure Rules"
  folder_uid       = grafana_folder.infrastructure.uid
  interval_seconds = 60

  rule {
    name           = "Systemd units failure"
    for            = "1m"
    condition      = "Threshold"
    no_data_state  = "OK"
    exec_err_state = "Error"
    annotations    = {}
    labels         = {}
    is_paused      = false

    data {
      ref_id = "Query"

      relative_time_range {
        from = 60
        to   = 0
      }

      datasource_uid = local.victoriametrics_uid
      model = jsonencode({
        datasource = {
          type = "prometheus"
          uid  = local.victoriametrics_uid
        }
        editorMode = "code"
        expr       = "sum(node_systemd_units{state=\"failed\"}) or vector(0)"
        instant    = true
        range      = false
        refId      = "Query"
      })
    }

    data {
      ref_id = "Value"

      relative_time_range {
        from = 60
        to   = 0
      }

      datasource_uid = "__expr__"
      model = jsonencode({
        datasource = {
          name = "Expression"
          type = "__expr__"
          uid  = "__expr__"
        }
        expression = "Query"
        reducer    = "last"
        refId      = "Value"
        type       = "reduce"
      })
    }

    data {
      ref_id = "Threshold"

      relative_time_range {
        from = 60
        to   = 0
      }

      datasource_uid = "__expr__"
      model = jsonencode({
        conditions = [
          {
            evaluator = {
              params = [0]
              type   = "gt"
            }
          },
        ]
        datasource = {
          name = "Expression"
          type = "__expr__"
          uid  = "__expr__"
        }
        expression = "Value"
        refId      = "Threshold"
        type       = "threshold"
      })
    }
  }

  rule {
    name           = "HTTP Service Down"
    for            = "5m"
    condition      = "Threshold"
    no_data_state  = "OK"
    exec_err_state = "Error"
    annotations    = {}
    labels         = {}
    is_paused      = false

    data {
      ref_id = "Query"

      relative_time_range {
        from = 60
        to   = 0
      }

      datasource_uid = local.victoriametrics_uid
      model = jsonencode({
        datasource = {
          type = "prometheus"
          uid  = local.victoriametrics_uid
        }
        editorMode = "code"
        expr       = "count(probe_success == 0) or vector(0)"
        instant    = true
        range      = false
        refId      = "Query"
      })
    }

    data {
      ref_id = "Value"

      relative_time_range {
        from = 60
        to   = 0
      }

      datasource_uid = "__expr__"
      model = jsonencode({
        datasource = {
          name = "Expression"
          type = "__expr__"
          uid  = "__expr__"
        }
        expression = "Query"
        reducer    = "last"
        refId      = "Value"
        type       = "reduce"
      })
    }

    data {
      ref_id = "Threshold"

      relative_time_range {
        from = 60
        to   = 0
      }

      datasource_uid = "__expr__"
      model = jsonencode({
        conditions = [
          {
            evaluator = {
              params = [0]
              type   = "gt"
            }
          },
        ]
        datasource = {
          name = "Expression"
          type = "__expr__"
          uid  = "__expr__"
        }
        expression = "Value"
        refId      = "Threshold"
        type       = "threshold"
      })
    }
  }
}

resource "grafana_contact_point" "email" {
  name = "Email"

  email {
    addresses    = ["lin.yinfeng@outlook.com"]
    subject      = "{{ template \"default.title\" . }}"
    message      = "{{ template \"default.message\" . }}"
    single_email = true
  }
}

resource "grafana_contact_point" "telegram_push" {
  name = "Telegram Push"

  telegram {
    token   = data.sops_file.predefined.data["telegram_bot_push"]
    chat_id = 148111617
    message = "{{ template \"default.message\" . }}"
  }
}

# singleton resource
resource "grafana_notification_policy" "policy" {
  group_by = ["grafana_folder", "alertname"]
  # default contact point
  contact_point = grafana_contact_point.telegram_push.name

  group_interval  = "5m"
  group_wait      = "30s"
  repeat_interval = "4h"
}
