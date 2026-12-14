{ config, lib, ... }:
let
  proxyLocation = {
    proxyPass = "http://127.0.0.1:${toString config.ports.vmauth}";
    extraConfig = ''
      proxy_read_timeout 300s;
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

  services.victoriametrics = {
    enable = true;
    listenAddress = "127.0.0.1:${toString config.ports.victoriametrics}";
    retentionPeriod = "90d";
    extraOptions = [
      "-memory.allowedPercent=20"
      "-inmemoryDataFlushInterval=1m"
      "-search.latencyOffset=1m"
    ];
  };

  services.nginx.virtualHosts."victoriametrics.*" = {
    forceSSL = true;
    inherit (config.security.acme.tfCerts."li7g_com".nginxSettings) sslCertificate sslCertificateKey;
    locations = {
      "/" = proxyLocation;
      "= /api/v1/write" = silentProxyLocation;
      "= /health" = silentProxyLocation;
    };
    extraConfig = ''
      client_max_body_size 64m;
    '';
  };

  services.vector.promScrapes.victoriametrics = {
    endpoint = "http://127.0.0.1:${toString config.ports.victoriametrics}/metrics";
    sinks = [
      "victoriametrics"
      "grafana_cloud"
    ];
    after = [ "victoriametrics.service" ];
  };
}
