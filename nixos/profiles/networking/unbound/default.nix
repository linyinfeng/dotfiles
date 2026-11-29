{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.lib.self) data;
  dn42Cfg = config.networking.dn42;
  dn42DnsEnable = dn42Cfg.enable && dn42Cfg.dns.enable;
  tailscaleEnable = config.services.tailscale.enable;
in
{
  assertions = [
    {
      assertion = !config.world.profiles.networking.resolved.enable;
      message = "networking.unbound profile conflicts with networking.resolved profile";
    }
    {
      assertion = !config.services.resolved.enable;
      message = "networking.unbound profile requires services.resolved to be disabled";
    }
  ];

  # networking.useNetworkd defaults services.resolved.enable to true in nixpkgs.
  services.resolved.enable = false;

  services.unbound = {
    enable = true;
    resolveLocalQueries = true;
    enableRootTrustAnchor = true;
    localControlSocketPath = "/run/unbound/unbound.ctl";
    settings = {
      server = {
        interface = [
          "127.0.0.1"
          "::1"
        ];
        access-control = [
          "127.0.0.0/8 allow"
          "::1/128 allow"
        ];
        tls-cert-bundle = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";

        num-threads = 2;
        so-reuseport = true;
        msg-cache-slabs = 2;
        rrset-cache-slabs = 2;
        infra-cache-slabs = 2;
        key-cache-slabs = 2;

        rrset-cache-size = "64m";
        msg-cache-size = "32m";

        outgoing-range = 4096;
        num-queries-per-thread = 2048;

        prefetch = true;
        prefetch-key = true;
        serve-expired = true;
        serve-expired-ttl = 86400;
        aggressive-nsec = true;
        qname-minimisation = true;

        domain-insecure =
          lib.optionals dn42DnsEnable dn42Cfg.dns.domains
          ++ lib.optional tailscaleEnable data.tailscale_tailnet_domain;
      };

      forward-zone =
        lib.optionals dn42DnsEnable (
          map (domain: {
            name = "${domain}.";
            forward-addr = dn42Cfg.dns.nameServers;
          }) dn42Cfg.dns.domains
        )
        ++ lib.optional tailscaleEnable {
          name = "${data.tailscale_tailnet_domain}.";
          forward-addr = [ "100.100.100.100" ];
        }
        ++ [
          {
            name = ".";
            forward-tls-upstream = true;
            forward-addr = [
              "1.1.1.1@853#one.one.one.one"
              "1.0.0.1@853#one.one.one.one"
              "8.8.8.8@853#dns.google"
              "8.8.4.4@853#dns.google"
            ];
          }
        ];
    };
  };

  systemd.services.unbound.serviceConfig.LimitNOFILE = 65536;
}
