{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.lib) personalOidc;
  inherit (config) ports;
  rpcPort = ports.transmission-rpc;
  dufsPort = ports.dufs-transmission;
  oauth2Locations = lib.mapAttrs (
    _: loc:
    loc
    // {
      extraConfig = ''
        if ($transmission_authority = "") { return 421; }
      ''
      + (loc.extraConfig or "");
    }
  ) (personalOidc.nginxLocations "$transmission_authority");
in
{
  world.profiles.services.personal-oidc.enable = lib.mkDefault true;

  services.transmission = {
    enable = true;
    package = pkgs.transmission_4;
    openFirewall = true;
    credentialsFile = config.sops.templates."transmission-credentials".path;
    settings = {
      rpc-port = rpcPort;
      rpc-bind-address = "::";
      rpc-authentication-required = true;
      rpc-whitelist-enabled = false;
      rpc-host-whitelist-enabled = false;
    };
  };

  services.dufs = {
    enable = true;
    user = "transmission";
    group = "transmission";
    servePath = "/var/lib/transmission/Downloads";
    bindAddresses = [ "127.0.0.1" ];
    port = dufsPort;
    settings = {
      path-prefix = "/files";
      allow-search = true;
      allow-archive = true;
      allow-hash = true;
    };
  };
  systemd.services.dufs.after = [ "transmission.service" ];

  services.nginx = {
    appendHttpConfig = ''
      map "$host:$server_port" $transmission_authority {
        default "";
        "transmission.li7g.com:${toString ports.https-internal}" "transmission.li7g.com:${toString ports.https-alternative}";
        "transmission.li7g.com:${toString ports.https}" "transmission.li7g.com";
        "transmission.ts.li7g.com:${toString ports.https}" "transmission.ts.li7g.com";
      }
    '';
    virtualHosts."transmission.*" = {
      forceSSL = true;
      inherit (config.security.acme.tfCerts."li7g_com".nginxSettings) sslCertificate sslCertificateKey;
      locations = oauth2Locations // {
        "/transmission".proxyPass =
          "http://localhost:${toString config.services.transmission.settings.rpc-port}";
        "= /files" = {
          extraConfig = ''
            if ($transmission_authority = "") { return 421; }
            return 301 /files/;
          '';
        };
        "/files/" = {
          proxyPass = "http://127.0.0.1:${toString dufsPort}";
          extraConfig = ''
            if ($transmission_authority = "") { return 421; }
            ${personalOidc.authRequest}
            ${personalOidc.loginRedirect}
            client_max_body_size 0;
            proxy_buffering off;
          '';
        };
      };
    };
  };

  services.samba.settings.transmission = {
    "path" = "/var/lib/transmission/Downloads";
    "read only" = true;
    "browseable" = true;
    "comment" = "Transmission downloads";
  };

  sops.templates."transmission-credentials".content = builtins.toJSON {
    rpc-username = config.sops.placeholder."transmission_username";
    rpc-password = config.sops.placeholder."transmission_password";
  };

  sops.secrets."transmission_username" = {
    terraformOutput.enable = true;
    restartUnits = [ "transmission.service" ];
  };
  sops.secrets."transmission_password" = {
    terraformOutput.enable = true;
    restartUnits = [ "transmission.service" ];
  };
}
