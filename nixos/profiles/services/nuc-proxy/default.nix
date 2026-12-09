{
  config,
  lib,
  pkgs,
  ...
}:
let
  mkProxy =
    {
      proxyWebsockets ? false,
      extraConfig ? "",
    }:
    {
      forceSSL = true;
      inherit (config.security.acme.tfCerts."li7g_com".nginxSettings) sslCertificate sslCertificateKey;
      locations."/" = {
        inherit proxyWebsockets;
        proxyPass = "https://nuc";
        extraConfig = ''
          proxy_ssl_server_name on;
          proxy_ssl_name nuc.li7g.com;
          proxy_ssl_verify on;
          proxy_ssl_verify_depth 3;
          proxy_ssl_trusted_certificate ${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt;
        ''
        + extraConfig;
      };
    };
  virtualHosts = {
    "nuc-proxy.*" = mkProxy { };
    "hydra-proxy.*" = mkProxy { };
    "hermes-proxy.li7g.com" = mkProxy {
      proxyWebsockets = true;
      extraConfig = ''
        proxy_read_timeout 600s;
      '';
    };
  };
in
{
  options.services.nuc-proxy.virtualHosts = lib.mkOption {
    type = lib.types.listOf (lib.types.enum (builtins.attrNames virtualHosts));
    default = [ ];
    description = "NUC proxy virtual hosts served on this machine.";
  };

  config.services.nginx = {
    # Names must resolve at runtime: resolving them in the config test races
    # the local DNS resolver at boot (test fails -> start-limit-hit, never self-heals).
    # `resolve` needs a shared-memory `zone`; `resolver` is http/server/location-only.
    resolver = {
      addresses =
        if config.services.resolved.enable then
          [ "127.0.0.53" ]
        else if config.services.unbound.enable then
          [
            "127.0.0.1"
            "[::1]"
          ]
        else
          map (addr: if lib.hasInfix ":" addr then "[${addr}]" else addr) config.networking.nameservers;
      valid = "300s";
    };
    upstreams."nuc".extraConfig = ''
      zone nuc 64k;
      server nuc.ts.li7g.com:${toString config.ports.https} resolve;
      server nuc.dn42.li7g.com:${toString config.ports.https} resolve;
      server nuc.li7g.com:${toString config.ports.https-alternative} backup resolve;
    '';
    virtualHosts = lib.getAttrs config.services.nuc-proxy.virtualHosts virtualHosts;
  };
}
