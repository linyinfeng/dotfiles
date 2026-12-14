{ config, lib, ... }:
let
  cfg = config.services.nginx;
in
{
  options = {
    services.nginx.openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = true;
    };
  };
  config = {
    services.nginx = {
      enable = true;
      recommendedProxySettings = true;
      recommendedTlsSettings = true;
      recommendedOptimisation = true;
      recommendedGzipSettings = true;
      appendHttpConfig = ''
        access_log /var/log/nginx/access.log combined buffer=64k flush=30s;
      '';

      virtualHosts."_" = {
        default = true;
        rejectSSL = true;
        extraConfig = ''
          access_log off;
        '';
        locations."/".return = "444";
      };
    };

    networking.firewall.allowedTCPPorts = lib.mkIf cfg.openFirewall [
      cfg.defaultHTTPListenPort
      cfg.defaultSSLListenPort
    ];
    networking.firewall.allowedUDPPorts = lib.mkIf cfg.openFirewall [ cfg.defaultSSLListenPort ];
  };
}
