{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Units that read credentials/secrets from sops.templates."mastodon-extra-env".
  extraEnvUnits = [
    "mastodon-media-auto-remove.service"
    "mastodon-sidekiq-all.service"
    "mastodon-web.service"
  ];

  # Units that send mail; they get SMTP_PASSWORD from .secrets_env, which
  # mastodon-init-dirs (re)writes from the mail-password credential.
  mailUnits = [
    "mastodon-sidekiq-all.service"
    "mastodon-web.service"
  ];
in
lib.mkMerge [
  {
    services.mastodon = {
      enable = true;
      enableUnixSocket = true;
      database = {
        host = "/run/postgresql";
        name = "mastodon";
        user = "mastodon";
      };
      mediaAutoRemove = {
        enable = true;
        olderThanDays = 60;
        startAt = "daily";
      };
      smtp = {
        authenticate = true;
        host = "smtp.li7g.com";
        port = config.ports.smtp-starttls;
        user = "mastodon@li7g.com";
        fromAddress = "mastodon@li7g.com";
        # type is null or path, add a leading /
        passwordFile = "/$CREDENTIALS_DIRECTORY/mail-password";
      };
      localDomain = "li7g.com";
      configureNginx = false;
      extraConfig = {
        WEB_DOMAIN = "mastodon.li7g.com";
        ALTERNATE_DOMAINS = lib.concatStringsSep "," [ "social.li7g.com" ];
        SINGLE_USER_MODE = "true";
        S3_ENABLED = "true";
        S3_BUCKET = config.lib.self.data.b2_mastodon_media_bucket_name;
        S3_REGION = config.lib.self.data.b2_s3_region;
        S3_ENDPOINT = config.lib.self.data.b2_s3_api_url;
        S3_ALIAS_HOST = "b2.li7g.com/file/${config.lib.self.data.b2_mastodon_media_bucket_name}";
        OIDC_ENABLED = "true";
        OIDC_DISPLAY_NAME = "Zitadel";
        OIDC_ISSUER = config.lib.self.data.zitadel_issuer;
        OIDC_DISCOVERY = "true";
        OIDC_SCOPE = "openid,profile,email";
        OIDC_UID_FIELD = "sub";
        OIDC_CLIENT_ID = config.lib.self.data.zitadel_mastodon_client_id;
        OIDC_REDIRECT_URI = "https://mastodon.li7g.com/auth/auth/openid_connect/callback";
        OIDC_CLIENT_AUTH_METHOD = "basic";
        OIDC_USE_PKCE = "true";
        OIDC_IDP_LOGOUT_REDIRECT_URI = "https://mastodon.li7g.com/";
        OMNIAUTH_ONLY = "true";
      };
      extraEnvFiles = [ config.sops.templates."mastodon-extra-env".path ];
      webProcesses = 0;
      sidekiqThreads = 5;
      streamingProcesses = 1;
    };
    users.users.${config.services.mastodon.user}.shell = pkgs.bash;
    systemd.services.mastodon-init-dirs.serviceConfig.LoadCredential = [
      "mail-password:${config.sops.secrets."mail_password".path}"
    ];
    sops.templates."mastodon-extra-env".content = ''
      AWS_ACCESS_KEY_ID=${config.sops.placeholder."b2_mastodon_media_key_id"}
      AWS_SECRET_ACCESS_KEY=${config.sops.placeholder."b2_mastodon_media_access_key"}
      OIDC_CLIENT_SECRET=${config.sops.placeholder."zitadel_mastodon_client_secret"}
    '';
    services.postgresql.ensureDatabases = [ "mastodon" ];
    services.postgresql.ensureUsers = [
      {
        name = "mastodon";
        ensureDBOwnership = true;
      }
    ];
    sops.secrets."mail_password" = {
      terraformOutput.enable = true;
      restartUnits = [ "mastodon-init-dirs.service" ] ++ mailUnits;
    };
    sops.secrets."b2_mastodon_media_key_id" = {
      terraformOutput.enable = true;
      restartUnits = extraEnvUnits;
    };
    sops.secrets."b2_mastodon_media_access_key" = {
      terraformOutput.enable = true;
      restartUnits = extraEnvUnits;
    };
    sops.secrets."zitadel_mastodon_client_secret" = {
      terraformOutput.enable = true;
      restartUnits = extraEnvUnits;
    };
  }

  # reverse proxy
  {
    services.nginx.virtualHosts."mastodon.*" = {
      forceSSL = true;
      inherit (config.security.acme.tfCerts."li7g_com".nginxSettings) sslCertificate sslCertificateKey;
      serverAliases = [ "social.*" ];
      root = "${config.services.mastodon.package}/public/";
      locations."/system/".alias = "/var/lib/mastodon/public-system/";
      locations."/" = {
        tryFiles = "$uri @proxy";
      };
      locations."@proxy" = {
        proxyPass = "http://unix:/run/mastodon-web/web.socket";
        proxyWebsockets = true;
      };
      locations."/api/v1/streaming/" = {
        proxyPass = "http://unix:/run/mastodon-streaming/streaming-1.socket";
        proxyWebsockets = true;
      };
    };
    systemd.services.nginx.serviceConfig.SupplementaryGroups = [ config.services.mastodon.group ];
  }

  # backup
  { services.restic.backups.b2.paths = [ "/var/lib/mastodon" ]; }
]
