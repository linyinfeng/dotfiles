resource "zitadel_project" "mastodon" {
  org_id                 = one(data.zitadel_organizations.li7g.ids)
  name                   = "Mastodon"
  project_role_assertion = true
  project_role_check     = true
  has_project_check      = true
}

resource "zitadel_project_role" "mastodon_user" {
  org_id       = zitadel_project.mastodon.org_id
  project_id   = zitadel_project.mastodon.id
  role_key     = "user"
  display_name = "Mastodon user"
}

resource "zitadel_user_grant" "mastodon_yinfeng" {
  org_id     = zitadel_project.mastodon.org_id
  project_id = zitadel_project.mastodon.id
  user_id    = one(data.zitadel_human_users.yinfeng.user_ids)
  role_keys  = [zitadel_project_role.mastodon_user.role_key]
}

resource "zitadel_application_oidc" "mastodon" {
  org_id     = zitadel_project.mastodon.org_id
  project_id = zitadel_project.mastodon.id
  name       = "Mastodon"

  redirect_uris             = ["https://mastodon.li7g.com/auth/auth/openid_connect/callback"]
  post_logout_redirect_uris = ["https://mastodon.li7g.com/"]

  response_types = ["OIDC_RESPONSE_TYPE_CODE"]
  grant_types    = ["OIDC_GRANT_TYPE_AUTHORIZATION_CODE"]

  app_type                    = "OIDC_APP_TYPE_WEB"
  auth_method_type            = "OIDC_AUTH_METHOD_TYPE_BASIC"
  version                     = "OIDC_VERSION_1_0"
  dev_mode                    = false
  id_token_userinfo_assertion = true
  access_token_type           = "OIDC_TOKEN_TYPE_BEARER"
}

output "zitadel_mastodon_client_id" {
  value     = nonsensitive(zitadel_application_oidc.mastodon.client_id)
  sensitive = false
}

output "zitadel_mastodon_client_secret" {
  value     = zitadel_application_oidc.mastodon.client_secret
  sensitive = true
}
