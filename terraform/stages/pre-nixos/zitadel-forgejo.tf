locals {
  forgejo_roles = {
    "admin" = "Forgejo administrator"
    "user"  = "Forgejo user"
  }
}

resource "zitadel_project" "forgejo" {
  org_id                 = one(data.zitadel_organizations.li7g.ids)
  name                   = "Forgejo"
  project_role_assertion = true
  project_role_check     = true
  has_project_check      = true
}

resource "zitadel_project_role" "forgejo" {
  for_each = local.forgejo_roles

  org_id       = zitadel_project.forgejo.org_id
  project_id   = zitadel_project.forgejo.id
  role_key     = each.key
  display_name = each.value
}

resource "zitadel_user_grant" "forgejo_admin" {
  org_id     = zitadel_project.forgejo.org_id
  project_id = zitadel_project.forgejo.id
  user_id    = one(data.zitadel_human_users.yinfeng.user_ids)
  role_keys  = [zitadel_project_role.forgejo["admin"].role_key]
}

resource "zitadel_application_oidc" "forgejo" {
  org_id     = zitadel_project.forgejo.org_id
  project_id = zitadel_project.forgejo.id
  name       = "Forgejo"

  redirect_uris = [
    "https://git.li7g.com/user/oauth2/Zitadel/callback",
    "https://git-direct.li7g.com:8443/user/oauth2/Zitadel/callback",
    "https://git-direct.ts.li7g.com/user/oauth2/Zitadel/callback",
  ]
  post_logout_redirect_uris = [
    "https://git.li7g.com/",
    "https://git-direct.li7g.com:8443/",
    "https://git-direct.ts.li7g.com/",
  ]

  response_types = ["OIDC_RESPONSE_TYPE_CODE"]
  grant_types    = ["OIDC_GRANT_TYPE_AUTHORIZATION_CODE"]

  app_type                    = "OIDC_APP_TYPE_WEB"
  auth_method_type            = "OIDC_AUTH_METHOD_TYPE_BASIC"
  version                     = "OIDC_VERSION_1_0"
  dev_mode                    = false
  id_token_userinfo_assertion = true
  access_token_type           = "OIDC_TOKEN_TYPE_BEARER"
}

output "zitadel_forgejo_client_id" {
  value     = nonsensitive(zitadel_application_oidc.forgejo.client_id)
  sensitive = false
}

output "zitadel_forgejo_client_secret" {
  value     = zitadel_application_oidc.forgejo.client_secret
  sensitive = true
}
