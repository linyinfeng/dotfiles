{
  lib,
  config,
  ...
}:
let
  inherit (config.networking) hostName;
in
{
  world.profiles = {
    security.fail2ban.enable = lib.mkDefault true;
    services.frp-token.enable = lib.mkDefault true;
  };

  services.fail2ban.jails.frp = {
    filter = {
      Definition = {
        # frps is an L4 proxy and logs every incoming connection with the real
        # peer address (`[1.2.3.4:port]` or `[[2001:db8::1]:port]`), so ban
        # high-rate connection bursts (e.g. SSH brute-force scanners hitting
        # forwarded ports).
        failregex = ''\[[^\]]+\] get a user connection \[(?:\[)?<ADDR>(?:\])?:\d+\]$'';
        journalmatch = "_SYSTEMD_UNIT=frp-server.service";
      };
    };
    settings = {
      port = "${toString config.ports.frp-min}:${toString config.ports.frp-max}";
      protocol = "tcp,udp";
      findtime = "1m";
      maxretry = 15;
      bantime = "1h";
      "bantime.increment" = true;
    };
  };

  services.frp.instances."server" = {
    enable = true;
    role = "server";
    settings = {
      bindAddr = "::1";
      proxyBindAddr = "::";
      bindPort = config.ports.frp;
      auth.token = "{{ .Envs.FRP_TOKEN }}";
      allowPorts = [
        {
          start = config.ports.frp-min;
          end = config.ports.frp-max;
        }
      ];
      log.level = "info";
    };
    environmentFiles = [ config.sops.templates."frp-token-env".path ];
  };
  services.nginx.virtualHosts."frp-${hostName}.*" = {
    forceSSL = true;
    inherit (config.security.acme.tfCerts."li7g_com".nginxSettings) sslCertificate sslCertificateKey;
    locations."/" = {
      proxyPass = "http://[::1]:${toString config.ports.frp}";
      proxyWebsockets = true;
      extraConfig = ''
        proxy_read_timeout 1h;
        proxy_send_timeout 1h;
      '';
    };
  };
  networking.firewall.allowedTCPPortRanges = [
    {
      from = config.ports.frp-min;
      to = config.ports.frp-max;
    }
  ];
  networking.firewall.allowedUDPPortRanges = [
    {
      from = config.ports.frp-min;
      to = config.ports.frp-max;
    }
  ];
}
