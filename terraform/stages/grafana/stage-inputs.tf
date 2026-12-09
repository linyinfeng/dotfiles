# Stage interface: pre-nixos publishes these through its encrypted outputs file.

variable "terraform_input_path" {
  type = string
}

variable "predefined_secrets_path" {
  type = string
}

variable "pre_nixos_outputs_path" {
  type = string
}

data "sops_file" "terraform" {
  source_file = var.terraform_input_path
}

data "sops_file" "predefined" {
  source_file = var.predefined_secrets_path
}

data "sops_file" "pre_nixos" {
  source_file = var.pre_nixos_outputs_path
}

locals {
  pre_nixos                     = yamldecode(data.sops_file.pre_nixos.raw)
  cloudflare_zone_name          = nonsensitive(local.pre_nixos.cloudflare_com_li7g_zone_name.value)
  grafana_cloud_stack_slug      = nonsensitive(local.pre_nixos.grafana_cloud_stack_slug.value)
  victoriametrics_read_token    = local.pre_nixos.victoriametrics_read_token.value
  victorialogs_read_token       = local.pre_nixos.victorialogs_read_token.value
  zitadel_issuer                = nonsensitive(local.pre_nixos.zitadel_issuer.value)
  zitadel_grafana_client_id     = nonsensitive(local.pre_nixos.zitadel_grafana_client_id.value)
  zitadel_grafana_client_secret = local.pre_nixos.zitadel_grafana_client_secret.value
}
