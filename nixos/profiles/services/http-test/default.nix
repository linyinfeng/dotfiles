{ config, ... }:
{
  services.nginx.virtualHosts."http-test.*" = {
    addSSL = true;
    inherit (config.security.acme.tfCerts."li7g_com".nginxSettings) sslCertificate sslCertificateKey;
    locations."/".extraConfig = ''
      types { }
      default_type text/plain;
      return 200 "$scheme";
    '';
  };
}
