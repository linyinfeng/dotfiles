{ config, ... }:
{
  services.nginx.virtualHosts."li7g.com" = {
    forceSSL = true;
    inherit (config.security.acme.tfCerts."li7g_com".nginxSettings) sslCertificate sslCertificateKey;
    # matrix
    locations."/.well-known/matrix/" = {
      alias = "${./_root/matrix}/";
      extraConfig = ''
        add_header Access-Control-Allow-Origin '*' always;
      '';
    };
    locations."=/.well-known/matrix/server" = {
      alias = "${./_root/matrix/server.json}";
      extraConfig = ''
        default_type application/json;
      '';
    };
    locations."=/.well-known/matrix/client" = {
      alias = "${./_root/matrix/client.json}";
      extraConfig = ''
        add_header Access-Control-Allow-Origin '*' always;
        default_type application/json;
      '';
    };
    # mastodon
    locations."/.well-known/host-meta".extraConfig = ''
      return 301 https://mastodon.li7g.com$request_uri;
    '';
    locations."/.well-known/webfinger".extraConfig = ''
      return 301 https://mastodon.li7g.com$request_uri;
    '';
  };
}
