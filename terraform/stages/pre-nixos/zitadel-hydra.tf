resource "zitadel_application_oidc" "hydra" {
  org_id     = zitadel_project.infrastructure.org_id
  project_id = zitadel_project.infrastructure.id
  name       = "Hydra"

  redirect_uris = [
    "https://hydra.li7g.com/oidc-callback/zitadel",
    "https://hydra.li7g.com:8443/oidc-callback/zitadel",
    "https://hydra-proxy.li7g.com/oidc-callback/zitadel",
    "https://hydra.ts.li7g.com/oidc-callback/zitadel",
  ]
  post_logout_redirect_uris = [
    "https://hydra.li7g.com/",
    "https://hydra.li7g.com:8443/",
    "https://hydra-proxy.li7g.com/",
    "https://hydra.ts.li7g.com/",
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

output "zitadel_hydra_client_id" {
  value     = nonsensitive(zitadel_application_oidc.hydra.client_id)
  sensitive = false
}

output "zitadel_hydra_client_secret" {
  value     = zitadel_application_oidc.hydra.client_secret
  sensitive = true
}
