{
  config,
  pkgs,
  ...
}:
let
  inherit (config) ports;
  vhostTls = {
    forceSSL = true;
    inherit (config.security.acme.tfCerts."li7g_com".nginxSettings) sslCertificate sslCertificateKey;
  };
in
{
  services.garage = {
    enable = true;
    package = pkgs.garage_2;
    environmentFile = config.sops.templates."garage-env".path;
    settings = {
      db_engine = "lmdb";
      metadata_auto_snapshot_interval = "6h";
      replication_factor = 1;

      rpc_bind_addr = "127.0.0.1:${toString ports.garage-rpc}";
      rpc_public_addr = "127.0.0.1:${toString ports.garage-rpc}";

      s3_api = {
        s3_region = "garage";
        api_bind_addr = "[::1]:${toString ports.garage-s3}";
        root_domain = "s3.li7g.com";
      };
      s3_web = {
        bind_addr = "[::1]:${toString ports.garage-web}";
        root_domain = "s3-web.li7g.com";
      };
      admin = {
        api_bind_addr = "[::1]:${toString ports.garage-admin}";
      };
    };
  };

  sops.templates."garage-env".content = ''
    GARAGE_RPC_SECRET=${config.sops.placeholder."garage_rpc_secret"}
    GARAGE_ADMIN_TOKEN=${config.sops.placeholder."garage_admin_token"}
    GARAGE_METRICS_TOKEN=${config.sops.placeholder."garage_metrics_token"}
  '';
  sops.secrets."garage_rpc_secret" = {
    terraformOutput.enable = true;
    restartUnits = [ "garage.service" ];
  };
  sops.secrets."garage_admin_token" = {
    terraformOutput.enable = true;
    restartUnits = [ "garage.service" ];
  };
  sops.secrets."garage_metrics_token" = {
    terraformOutput.enable = true;
    restartUnits = [ "garage.service" ];
  };
  systemd.services.garage.restartTriggers = [ config.sops.templates."garage-env".content ];

  services.nginx.virtualHosts = {
    "s3.*" = vhostTls // {
      serverAliases = [ "*.s3.li7g.com" ];
      locations."/".proxyPass = "http://[::1]:${toString ports.garage-s3}";
      extraConfig = ''
        client_max_body_size 4G;
      '';
    };
    "s3-web.*" = vhostTls // {
      serverAliases = [ "*.s3-web.li7g.com" ];
      locations."/".proxyPass = "http://[::1]:${toString ports.garage-web}";
    };
    "garage-admin.*" = vhostTls // {
      locations."/".proxyPass = "http://[::1]:${toString ports.garage-admin}";
    };
  };

  services.vector.promScrapes.garage = {
    endpoint = "http://[::1]:${toString ports.garage-admin}/metrics";
    after = [ "garage.service" ];
    credentials = [ "garage_metrics_token" ];
    extraSource.auth = {
      strategy = "bearer";
      token = "SECRET[credentials.garage_metrics_token]";
    };
  };
}
