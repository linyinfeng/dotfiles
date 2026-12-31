resource "zitadel_project" "observability" {
  org_id                 = one(data.zitadel_organizations.li7g.ids)
  name                   = "Observability"
  project_role_assertion = true
  project_role_check     = true
  has_project_check      = true
}

resource "zitadel_project_role" "observability_read" {
  org_id       = zitadel_project.observability.org_id
  project_id   = zitadel_project.observability.id
  role_key     = "read"
  display_name = "Observability read-only access"
}

resource "zitadel_user_grant" "observability_yinfeng" {
  org_id     = zitadel_project.observability.org_id
  project_id = zitadel_project.observability.id
  user_id    = one(data.zitadel_human_users.yinfeng.user_ids)
  role_keys  = [zitadel_project_role.observability_read.role_key]
}

resource "zitadel_application_oidc" "observability" {
  org_id     = zitadel_project.observability.org_id
  project_id = zitadel_project.observability.id
  name       = "Observability"

  app_type         = "OIDC_APP_TYPE_NATIVE"
  auth_method_type = "OIDC_AUTH_METHOD_TYPE_NONE"
  version          = "OIDC_VERSION_1_0"
  dev_mode         = false

  redirect_uris  = []
  response_types = ["OIDC_RESPONSE_TYPE_CODE"]
  # Intentionally omit OIDC_GRANT_TYPE_REFRESH_TOKEN so every interactive
  # approval only grants a short-lived JWT access token.
  grant_types = ["OIDC_GRANT_TYPE_DEVICE_CODE"]

  access_token_type           = "OIDC_TOKEN_TYPE_JWT"
  access_token_role_assertion = true
}

output "zitadel_observability_client_id" {
  value     = nonsensitive(zitadel_application_oidc.observability.client_id)
  sensitive = false
}

output "zitadel_observability_project_id" {
  value     = zitadel_project.observability.id
  sensitive = false
}
