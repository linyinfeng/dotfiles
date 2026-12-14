variable "zitadel_preuserinfo_worker_path" {
  type = string
}

locals {
  zitadel_preuserinfo_hostname = "zitadel-actions.${cloudflare_zone.com_li7g.name}"
}

resource "cloudflare_worker" "zitadel_preuserinfo" {
  account_id = local.cloudflare_main_account_id
  name       = "zitadel-preuserinfo"
  subdomain = {
    enabled          = false
    previews_enabled = false
  }
  observability = {
    enabled            = true
    head_sampling_rate = 1
    logs = {
      enabled         = true
      invocation_logs = true
    }
  }
}

resource "cloudflare_worker_version" "zitadel_preuserinfo" {
  account_id         = local.cloudflare_main_account_id
  worker_id          = cloudflare_worker.zitadel_preuserinfo.id
  compatibility_date = "2026-12-01"
  main_module        = "index.js"
  modules = [{
    name           = "index.js"
    content_type   = "application/javascript+module"
    content_base64 = filebase64(var.zitadel_preuserinfo_worker_path)
  }]
  bindings = [
    {
      name = "ZITADEL_ISSUER"
      type = "plain_text"
      text = local.zitadel_issuer
    },
    {
      name = "ORG_ID"
      type = "plain_text"
      text = one(data.zitadel_organizations.li7g.ids)
    },
    {
      name = "CLIENT_ROLE_CLAIMS"
      type = "plain_text"
      text = jsonencode({
        (nonsensitive(zitadel_application_oidc.hydra.client_id)) = {
          project_id = zitadel_project.hydra.id
          claim_key  = "hydra_roles"
        }
        (nonsensitive(zitadel_application_oidc.forgejo.client_id)) = {
          project_id = zitadel_project.forgejo.id
          claim_key  = "forgejo_roles"
        }
        (nonsensitive(zitadel_application_oidc.agent_ssh.client_id)) = {
          project_id = zitadel_project.agent_ssh.id
          claim_key  = "agent_ssh_roles"
          role_claims = {
            agent = {
              linux_username = "agent"
            }
          }
        }
      })
    },
  ]

  lifecycle {
    create_before_destroy = true
  }
}

resource "cloudflare_workers_deployment" "zitadel_preuserinfo" {
  account_id  = local.cloudflare_main_account_id
  script_name = cloudflare_worker.zitadel_preuserinfo.name
  strategy    = "percentage"
  versions = [{
    percentage = 100
    version_id = cloudflare_worker_version.zitadel_preuserinfo.id
  }]
}

resource "cloudflare_workers_custom_domain" "zitadel_preuserinfo" {
  account_id = local.cloudflare_main_account_id
  zone_id    = cloudflare_zone.com_li7g.id
  hostname   = local.zitadel_preuserinfo_hostname
  service    = cloudflare_worker.zitadel_preuserinfo.name

  depends_on = [cloudflare_workers_deployment.zitadel_preuserinfo]
}

resource "zitadel_action_target" "preuserinfo" {
  name               = "preuserinfo-claims"
  endpoint           = "https://${local.zitadel_preuserinfo_hostname}/"
  target_type        = "REST_CALL"
  payload_type       = "PAYLOAD_TYPE_JWT"
  timeout            = "5s"
  interrupt_on_error = false

  # Zitadel resolves the endpoint hostname via DNS when creating the target
  # and rejects unresolved names with Errors.Target.DeniedURL; on a fresh
  # bootstrap, wait for custom-domain DNS propagation (re-run apply if raced).
  depends_on = [cloudflare_workers_custom_domain.zitadel_preuserinfo]
}

resource "zitadel_action_execution_function" "preuserinfo" {
  name       = "preuserinfo"
  target_ids = [zitadel_action_target.preuserinfo.id]
}
