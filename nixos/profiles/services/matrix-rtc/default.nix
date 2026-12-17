{ config, lib, ... }:
{
  services.livekit = {
    enable = true;
    openFirewall = false;
    keyFile = config.sops.templates."livekit-keys".path;
    settings = {
      port = config.ports.livekit;
      bind_addresses = [ "127.0.0.1" ];
      prometheus.port = config.ports.livekit-metrics;
      rtc = {
        tcp_port = config.ports.livekit-rtc-tcp;
        port_range_start = config.ports.livekit-rtc-udp-min;
        port_range_end = config.ports.livekit-rtc-udp-max;
        use_external_ip = false;
      };
      room.auto_create = false;
      webhook = {
        api_key = "lk-jwt-service";
        urls = [ "http://127.0.0.1:${toString config.ports.lk-jwt-service}/sfu_webhook" ];
      };
      turn = {
        enabled = true;
        domain = "rtc.li7g.com";
        cert_file = "/run/credentials/livekit.service/turn-cert";
        key_file = "/run/credentials/livekit.service/turn-key";
        udp_port = config.ports.turn;
        tls_port = config.ports.turn-tls;
        relay_range_start = config.ports.livekit-turn-relay-min;
        relay_range_end = config.ports.livekit-turn-relay-max;
      };
    };
  };

  systemd.services.livekit = {
    restartTriggers = [ config.sops.templates."livekit-keys".file ];
    serviceConfig.LoadCredential = [
      "turn-cert:${config.security.acme.tfCerts."li7g_com".fullChain}"
      "turn-key:${config.security.acme.tfCerts."li7g_com".key}"
    ];
  };

  services.lk-jwt-service = {
    enable = true;
    livekitUrl = "wss://rtc.li7g.com/livekit/sfu";
    keyFile = config.sops.templates."livekit-keys".path;
    port = config.ports.lk-jwt-service;
  };

  systemd.services.lk-jwt-service = {
    restartTriggers = [
      config.sops.templates."livekit-keys".file
      config.sops.templates."lk-jwt-as-registration".file
    ];
    environment = {
      LIVEKIT_JWT_BIND = lib.mkForce "127.0.0.1:${toString config.ports.lk-jwt-service}";
      LIVEKIT_FULL_ACCESS_HOMESERVERS = "li7g.com";
      LIVEKIT_HS_SERVER_NAME = "li7g.com";
      LIVEKIT_AS_REGISTRATION_FILE = "/run/credentials/lk-jwt-service.service/as-registration";
    };
    serviceConfig.LoadCredential = [
      "as-registration:${config.sops.templates."lk-jwt-as-registration".path}"
    ];
  };

  networking.firewall = {
    allowedTCPPorts = [
      config.ports.livekit-rtc-tcp
      config.ports.turn-tls
    ];
    allowedUDPPorts = [ config.ports.turn ];
    allowedUDPPortRanges = [
      {
        from = config.ports.livekit-rtc-udp-min;
        to = config.ports.livekit-rtc-udp-max;
      }
      {
        from = config.ports.livekit-turn-relay-min;
        to = config.ports.livekit-turn-relay-max;
      }
    ];
  };

  services.nginx.virtualHosts."rtc.*" = {
    forceSSL = true;
    inherit (config.security.acme.tfCerts."li7g_com".nginxSettings) sslCertificate sslCertificateKey;
    locations."^~ /livekit/jwt/" = {
      proxyPass = "http://127.0.0.1:${toString config.ports.lk-jwt-service}/";
    };
    locations."^~ /livekit/sfu/" = {
      proxyPass = "http://127.0.0.1:${toString config.ports.livekit}/";
      proxyWebsockets = true;
      extraConfig = ''
        proxy_send_timeout 120s;
        proxy_read_timeout 120s;
        proxy_buffering off;
        proxy_set_header Accept-Encoding gzip;
      '';
    };
  };

  sops.templates."livekit-keys".content = ''
    lk-jwt-service: ${config.sops.placeholder."livekit_api_secret"}
  '';
  sops.templates."lk-jwt-as-registration".content = ''
    as_token: ${config.sops.placeholder."lk_jwt_appservice_as_token"}
    hs_token: ${config.sops.placeholder."lk_jwt_appservice_hs_token"}
  '';

  sops.secrets = {
    "livekit_api_secret" = {
      terraformOutput.enable = true;
      restartUnits = [
        "livekit.service"
        "lk-jwt-service.service"
      ];
    };
    "lk_jwt_appservice_as_token" = {
      terraformOutput.enable = true;
      restartUnits = [ "lk-jwt-service.service" ];
    };
    "lk_jwt_appservice_hs_token" = {
      terraformOutput.enable = true;
      restartUnits = [ "lk-jwt-service.service" ];
    };
    "acme_li7g_com_private_key_pem".restartUnits = [ "livekit.service" ];
  };

  services.vector.promScrapes.livekit = {
    endpoint = "http://127.0.0.1:${toString config.ports.livekit-metrics}/metrics";
    after = [ "livekit.service" ];
  };
}
