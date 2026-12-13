{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.lib.self) data;
  syncOidc = pkgs.writers.writePython3Bin "forgejo-sync-oidc" { doCheck = false; } (
    builtins.readFile ./_sync_oidc.py
  );
  zitadelOidcSpec = (pkgs.formats.json { }).generate "forgejo-zitadel-oidc.json" {
    name = "Zitadel";
    provider = "openidConnect";
    key = data.zitadel_forgejo_client_id;
    auto_discover_url = "${data.zitadel_issuer}/.well-known/openid-configuration";
    scopes = [
      "openid"
      "profile"
      "email"
    ];
    group_claim_name = "forgejo_roles";
    admin_group = "admin";
    skip_local_2fa = true;
  };
in
{
  services.nginx.virtualHosts."git.*" = {
    serverAliases = [ "git-direct.*" ];
    forceSSL = true;
    inherit (config.security.acme.tfCerts."li7g_com".nginxSettings) sslCertificate sslCertificateKey;
    locations."/" = {
      proxyPass = "http://127.0.0.1:${toString config.ports.forgejo}";
      # git push packs can exceed nginx default 1m body limit
      extraConfig = "client_max_body_size 0;";
    };
  };

  services.forgejo = {
    enable = true;
    package = pkgs.forgejo;
    settings.server = {
      DOMAIN = "git.li7g.com";
      SSH_DOMAIN = "git-direct.li7g.com";
      ROOT_URL = "https://git.li7g.com/";
      HTTP_PORT = config.ports.forgejo;
      SSH_PORT = config.ports.ssh;
      START_SSH_SERVER = false;
      DISABLE_SSH = false;
    };
    settings.session.COOKIE_SECURE = true;
    settings.service.DISABLE_REGISTRATION = true;
    settings.oauth2_client = {
      ENABLE_AUTO_REGISTRATION = true;
      ACCOUNT_LINKING = "login";
      USERNAME = "preferred_username";
      UPDATE_AVATAR = true;
      REGISTER_EMAIL_CONFIRM = false;
    };
    settings.mailer = {
      ENABLED = true;
      PROTOCOL = "smtp+starttls";
      SMTP_ADDR = "smtp.li7g.com";
      SMTP_PORT = config.ports.smtp-starttls;
      USER = "git@li7g.com";
      FROM = "git@li7g.com";
    };
    secrets.mailer.PASSWD = config.sops.secrets."mail_password".path;
    database = {
      type = "postgres";
      createDatabase = true;
      user = "forgejo";
      name = "forgejo";
      socket = "/run/postgresql";
    };
  };

  sops.secrets."mail_password" = {
    terraformOutput.enable = true;
    restartUnits = [ "forgejo.service" ];
  };

  sops.secrets."zitadel_forgejo_client_secret" = {
    terraformOutput.enable = true;
    restartUnits = [ "forgejo.service" ];
  };

  systemd.services.forgejo = {
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    environment = lib.mkIf config.networking.fw-proxy.enable config.networking.fw-proxy.environment;
    serviceConfig.LoadCredential = [
      "zitadel-forgejo-client-secret:${config.sops.secrets."zitadel_forgejo_client_secret".path}"
    ];
    preStart = lib.mkAfter ''
      ${lib.getExe syncOidc} \
        --forgejo-bin "${lib.getExe config.services.forgejo.package}" \
        --app-ini "${config.services.forgejo.customDir}/conf/app.ini" \
        --spec "${zitadelOidcSpec}" \
        --secret-file "$CREDENTIALS_DIRECTORY/zitadel-forgejo-client-secret" \
        --stamp-file "${config.services.forgejo.stateDir}/oidc-sync.sha256"
    '';
  };

  # INSTALL_LOCK disables the web wizard, so the initial admin is created via CLI
  sops.secrets."forgejo_admin_password" = {
    terraformOutput.enable = true;
    # unit runs as forgejo and must read the secret
    owner = "forgejo";
    group = "forgejo";
    mode = "0440";
    restartUnits = [ "forgejo-admin-init.service" ];
  };

  systemd.services.forgejo-admin-init = {
    after = [
      "forgejo.service"
      "postgresql.service"
    ];
    requires = [ "forgejo.service" ];
    wantedBy = [ "multi-user.target" ];
    path = [ config.services.forgejo.package ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = config.services.forgejo.user;
      Group = config.services.forgejo.group;
    };
    script = ''
      cfg="${config.services.forgejo.customDir}/conf/app.ini"
      # forgejo refuses to run as root; unit runs as the forgejo user
      if ! forgejo --config "$cfg" admin user list 2>/dev/null | grep -qw yinfeng; then
        forgejo --config "$cfg" admin user create \
          --username yinfeng \
          --email lin.yinfeng@outlook.com \
          --password "$(cat ${config.sops.secrets."forgejo_admin_password".path})" \
          --admin
      fi
    '';
  };
}
