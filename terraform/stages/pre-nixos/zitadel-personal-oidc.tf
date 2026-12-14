resource "zitadel_project" "personal_oidc" {
  org_id                 = one(data.zitadel_organizations.li7g.ids)
  name                   = "Personal Apps"
  project_role_assertion = true
  project_role_check     = true
  has_project_check      = true
}

resource "zitadel_project_role" "personal_oidc_user" {
  org_id       = zitadel_project.personal_oidc.org_id
  project_id   = zitadel_project.personal_oidc.id
  role_key     = "user"
  display_name = "Personal Apps user"
}

resource "zitadel_user_grant" "personal_oidc_yinfeng" {
  org_id     = zitadel_project.personal_oidc.org_id
  project_id = zitadel_project.personal_oidc.id
  user_id    = one(data.zitadel_human_users.yinfeng.user_ids)
  role_keys  = [zitadel_project_role.personal_oidc_user.role_key]
}

resource "zitadel_application_oidc" "personal_oidc" {
  org_id     = zitadel_project.personal_oidc.org_id
  project_id = zitadel_project.personal_oidc.id
  name       = "Personal Apps"

  redirect_uris = [
    "https://agent.li7g.com/oauth2/callback",
    "https://agent.li7g.com:8443/oauth2/callback",
    "https://agent.ts.li7g.com/oauth2/callback",
    "https://hermes.li7g.com:8443/oauth2/callback",
    "https://hermes-proxy.li7g.com/oauth2/callback",
    "https://hledger.li7g.com/oauth2/callback",
    "https://hledger.ts.li7g.com/oauth2/callback",
    "https://pi-web.li7g.com/oauth2/callback",
    "https://pi-web.li7g.com:8443/oauth2/callback",
    "https://pi-web.ts.li7g.com/oauth2/callback",
    "https://transmission.li7g.com/oauth2/callback",
    "https://transmission.li7g.com:8443/oauth2/callback",
    "https://transmission.ts.li7g.com/oauth2/callback",
  ]
  response_types              = ["OIDC_RESPONSE_TYPE_CODE"]
  grant_types                 = ["OIDC_GRANT_TYPE_AUTHORIZATION_CODE"]
  app_type                    = "OIDC_APP_TYPE_WEB"
  auth_method_type            = "OIDC_AUTH_METHOD_TYPE_BASIC"
  version                     = "OIDC_VERSION_1_0"
  dev_mode                    = false
  id_token_userinfo_assertion = true
  access_token_type           = "OIDC_TOKEN_TYPE_BEARER"
}

resource "random_id" "personal_oidc_cookie" {
  byte_length = 32
}

output "zitadel_personal_oidc_client_id" {
  value = nonsensitive(zitadel_application_oidc.personal_oidc.client_id)
}

output "zitadel_personal_oidc_client_secret" {
  value     = zitadel_application_oidc.personal_oidc.client_secret
  sensitive = true
}

output "personal_oidc_cookie_secret" {
  value     = random_id.personal_oidc_cookie.b64_url
  sensitive = true
}
