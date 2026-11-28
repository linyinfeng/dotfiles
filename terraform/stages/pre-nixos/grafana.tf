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

# stage interface for grafana
output "grafana_cloud_stack_slug" {
  value     = grafana_cloud_stack.yinfeng.slug
  sensitive = false
}

# self-monitoring Prometheus remote_write push credentials (consumed by toucan vector)
output "grafana_cloud_prom_remote_write_endpoint" {
  value     = grafana_cloud_stack.yinfeng.prometheus_remote_write_endpoint
  sensitive = false
}
output "grafana_cloud_prom_username" {
  value     = tostring(grafana_cloud_stack.yinfeng.prometheus_user_id)
  sensitive = false
}
output "grafana_cloud_prom_token" {
  value     = grafana_cloud_access_policy_token.logging.token
  sensitive = true
}
