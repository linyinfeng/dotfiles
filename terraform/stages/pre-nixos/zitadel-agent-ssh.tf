resource "zitadel_project" "agent_ssh" {
  org_id                 = one(data.zitadel_organizations.li7g.ids)
  name                   = "Agent SSH"
  project_role_assertion = true
  project_role_check     = true
  has_project_check      = true
}

resource "zitadel_project_role" "agent_ssh_agent" {
  org_id       = zitadel_project.agent_ssh.org_id
  project_id   = zitadel_project.agent_ssh.id
  role_key     = "agent"
  display_name = "Agent SSH user"
}

resource "zitadel_user_grant" "agent_ssh_yinfeng" {
  org_id     = zitadel_project.agent_ssh.org_id
  project_id = zitadel_project.agent_ssh.id
  user_id    = one(data.zitadel_human_users.yinfeng.user_ids)
  role_keys  = [zitadel_project_role.agent_ssh_agent.role_key]
}

resource "zitadel_application_oidc" "agent_ssh" {
  org_id     = zitadel_project.agent_ssh.org_id
  project_id = zitadel_project.agent_ssh.id
  name       = "Agent SSH"

  redirect_uris  = []
  response_types = ["OIDC_RESPONSE_TYPE_CODE"]
  grant_types    = ["OIDC_GRANT_TYPE_DEVICE_CODE"]

  app_type                    = "OIDC_APP_TYPE_NATIVE"
  auth_method_type            = "OIDC_AUTH_METHOD_TYPE_NONE"
  version                     = "OIDC_VERSION_1_0"
  dev_mode                    = false
  id_token_role_assertion     = true
  id_token_userinfo_assertion = true
  access_token_type           = "OIDC_TOKEN_TYPE_BEARER"
}

resource "random_id" "oidc_pam_token_encryption_key" {
  byte_length = 32
}

output "zitadel_agent_ssh_client_id" {
  value     = nonsensitive(zitadel_application_oidc.agent_ssh.client_id)
  sensitive = false
}

output "oidc_pam_token_encryption_key" {
  value     = random_id.oidc_pam_token_encryption_key.b64_std
  sensitive = true
}
