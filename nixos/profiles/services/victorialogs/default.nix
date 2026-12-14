{ config, lib, ... }:
let
  proxyLocation = {
    proxyPass = "http://127.0.0.1:${toString config.ports.vmauth}";
    extraConfig = ''
      proxy_buffering off;
      proxy_read_timeout 600s;
    '';
  };
  silentProxyLocation = proxyLocation // {
    extraConfig = ''
      ${proxyLocation.extraConfig}
      access_log off;
    '';
  };
in
{
  world.profiles.services.vmauth.enable = lib.mkDefault true;

  services.victorialogs = {
    enable = true;
    listenAddress = "127.0.0.1:${toString config.ports.victorialogs}";
    extraOptions = [
      "-retentionPeriod=90d"
      "-memory.allowedPercent=20"
      "-inmemoryDataFlushInterval=1m"
    ];
  };

  systemd.services.victorialogs.serviceConfig.LimitNOFILE = 1048576;

  services.nginx.virtualHosts."victorialogs.*" = {
    forceSSL = true;
    inherit (config.security.acme.tfCerts."li7g_com".nginxSettings) sslCertificate sslCertificateKey;
    locations = {
      "/" = proxyLocation;
      "= /insert/jsonline" = silentProxyLocation;
      "= /health" = silentProxyLocation;
    };
    extraConfig = ''
      client_max_body_size 64m;
    '';
  };

  services.vector.promScrapes.victorialogs = {
    endpoint = "http://127.0.0.1:${toString config.ports.victorialogs}/metrics";
    sinks = [
      "victoriametrics"
      "grafana_cloud"
    ];
    after = [ "victorialogs.service" ];
  };
}
