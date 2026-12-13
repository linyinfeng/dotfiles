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
      proxyReadTimeout ? "60s",
      proxySendTimeout ? proxyReadTimeout,
      clientMaxBodySize ? null,
      requestBuffering ? true,
      buffering ? true,
      extraConfig ? "",
    }:
    {
      forceSSL = true;
      inherit (config.security.acme.tfCerts."li7g_com".nginxSettings) sslCertificate sslCertificateKey;
      locations."/" = {
        proxyPass = "https://nuc";
        extraConfig = ''
          proxy_http_version 1.1;
          proxy_ssl_server_name on;
          proxy_ssl_name nuc.li7g.com;
          proxy_ssl_verify on;
          proxy_ssl_verify_depth 3;
          proxy_ssl_trusted_certificate ${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt;
          proxy_ssl_session_reuse on;
          proxy_connect_timeout 4s;
          proxy_send_timeout ${proxySendTimeout};
          proxy_read_timeout ${proxyReadTimeout};
          proxy_next_upstream error timeout invalid_header http_502 http_503 http_504;
          proxy_next_upstream_tries 3;
          proxy_next_upstream_timeout 12s;
        ''
        + (
          if proxyWebsockets then
            ''
              proxy_set_header Upgrade $http_upgrade;
              proxy_set_header Connection $nuc_proxy_connection_upgrade;
            ''
          else
            ''
              proxy_set_header Connection "";
            ''
        )
        + lib.optionalString (clientMaxBodySize != null) ''
          client_max_body_size ${clientMaxBodySize};
        ''
        + lib.optionalString (!requestBuffering) ''
          proxy_request_buffering off;
        ''
        + lib.optionalString (!buffering) ''
          proxy_buffering off;
        ''
        + extraConfig;
      };
    };
  virtualHosts = {
    "git.*" = mkProxy {
      proxyReadTimeout = "300s";
      clientMaxBodySize = "0";
      requestBuffering = false;
    };
    "hydra-proxy.*" = mkProxy { };
    "hermes-proxy.li7g.com" = mkProxy {
      proxyWebsockets = true;
      proxyReadTimeout = "600s";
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
    appendHttpConfig = ''
      map $http_upgrade $nuc_proxy_connection_upgrade {
        default upgrade;
        "" "";
      }
      resolver_timeout 5s;
    '';
    upstreams."nuc".extraConfig = ''
      zone nuc 64k;
      least_conn;
      server nuc.ts.li7g.com:${toString config.ports.https} max_fails=2 fail_timeout=15s resolve;
      server nuc.dn42.li7g.com:${toString config.ports.https} max_fails=2 fail_timeout=15s resolve;
      server nuc.li7g.com:${toString config.ports.https-alternative} max_fails=2 fail_timeout=15s backup resolve;
      keepalive 32;
      keepalive_requests 1000;
      keepalive_timeout 60s;
    '';
    virtualHosts = lib.getAttrs config.services.nuc-proxy.virtualHosts virtualHosts;
  };
}
