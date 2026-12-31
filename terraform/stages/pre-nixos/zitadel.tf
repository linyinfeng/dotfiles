locals {
  zitadel_domain = nonsensitive(data.sops_file.terraform.data["zitadel.domain"])
  zitadel_issuer = "https://${local.zitadel_domain}"
}

provider "zitadel" {
  domain       = local.zitadel_domain
  access_token = data.sops_file.terraform.data["zitadel.token"]
}

data "zitadel_organizations" "li7g" {
  is_default = true
}

data "zitadel_human_users" "yinfeng" {
  org_id       = one(data.zitadel_organizations.li7g.ids)
  email        = "lin.yinfeng@outlook.com"
  email_method = "TEXT_QUERY_METHOD_EQUALS_IGNORE_CASE"

  lifecycle {
    postcondition {
      condition     = length(self.user_ids) == 1
      error_message = "The yinfeng email must match exactly one Zitadel user."
    }
  }
}

output "zitadel_issuer" {
  value     = local.zitadel_issuer
  sensitive = false
}

output "zitadel_yinfeng_user_id" {
  value     = one(data.zitadel_human_users.yinfeng.user_ids)
  sensitive = false
}
