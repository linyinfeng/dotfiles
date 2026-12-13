resource "zitadel_project" "grafana" {
  org_id                 = one(data.zitadel_organizations.li7g.ids)
  name                   = "Grafana Cloud"
  project_role_assertion = true
  project_role_check     = true
  has_project_check      = true
}

resource "zitadel_project_role" "grafana_admin" {
  org_id       = zitadel_project.grafana.org_id
  project_id   = zitadel_project.grafana.id
  role_key     = "admin"
  display_name = "Grafana administrator"
}

resource "zitadel_user_grant" "grafana_admin" {
  org_id     = zitadel_project.grafana.org_id
  project_id = zitadel_project.grafana.id
  user_id    = one(data.zitadel_human_users.yinfeng.user_ids)
  role_keys  = [zitadel_project_role.grafana_admin.role_key]
}

resource "zitadel_application_oidc" "grafana" {
  org_id     = zitadel_project.grafana.org_id
  project_id = zitadel_project.grafana.id
  name       = "Grafana Cloud"

  redirect_uris             = ["https://${grafana_cloud_stack.yinfeng.name}/login/generic_oauth"]
  post_logout_redirect_uris = ["https://${grafana_cloud_stack.yinfeng.name}/login"]

  response_types = ["OIDC_RESPONSE_TYPE_CODE"]
  grant_types = [
    "OIDC_GRANT_TYPE_AUTHORIZATION_CODE",
    "OIDC_GRANT_TYPE_REFRESH_TOKEN",
  ]

  app_type         = "OIDC_APP_TYPE_WEB"
  auth_method_type = "OIDC_AUTH_METHOD_TYPE_BASIC"
  version          = "OIDC_VERSION_1_0"
  dev_mode         = false

  id_token_role_assertion     = true
  id_token_userinfo_assertion = true
  access_token_type           = "OIDC_TOKEN_TYPE_BEARER"
}

output "zitadel_grafana_client_id" {
  value     = nonsensitive(zitadel_application_oidc.grafana.client_id)
  sensitive = false
}

output "zitadel_grafana_client_secret" {
  value     = zitadel_application_oidc.grafana.client_secret
  sensitive = true
}
