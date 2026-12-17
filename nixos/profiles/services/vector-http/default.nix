{
  config,
  lib,
  pkgs,
  ...
}:
let
  yamlFormat = pkgs.formats.yaml { };
  servicesCnameMappings = config.lib.self.data.service_cname_mappings;
  unproxiedServiceUrls = {
    prebuilt-zip = [
      {
        url = "https://prebuilt.zip";
        code = 302;
      }
    ];
    transmission = [
      # do not test transmission daemon:
      # too many unsuccessful login attempts. please restart transmission-daemon.
      # {
      #   url = "https://transmission.ts.li7g.com/transmission";
      #   code = 401;
      # }
      {
        url = "https://transmission.ts.li7g.com/files/";
        code = 302;
      }
    ];
    jellyfin = [
      {
        url = "https://jellyfin.ts.li7g.com/web/";
        code = 200;
      }
    ];
    mc = [
      # currently not hosted
      # {
      #   url = "https://mc.ts.li7g.com";
      #   code = 200;
      # }
    ];
    hydra = [
      {
        url = "https://hydra.ts.li7g.com";
        code = 200;
      }
    ];
    hermes = [
      {
        url = "https://hermes.li7g.com:8443/api/status";
        code = 401;
      }
    ];
    hydra-runner = [
      {
        url = "https://hydra-runner.ts.li7g.com/status";
        code = 200;
      }
    ];
    git-direct = [
      {
        url = "https://git-direct.ts.li7g.com";
        code = 200;
      }
    ];
    cache-overlay = [
      {
        url = "https://cache-overlay.ts.li7g.com/cache-li7g-com/zhl06z4lrfrkw5rp0hnjjfrgsclzvxpm.narinfo";
        code = 200;
      }
    ];
    smtp = [ ];
    teamspeak = [ ];
    subscription = [ ];
    # rathole-ad-hoc = [ ];
    home-assistant = [ ];
    portal = [ ];
    sicp-staging = [
      {
        url = "https://sicp-staging.li7g.com:8443";
        code = 302;
      }
    ];
    pi-web = [ ];
    agent = [ ];
    frp-nuc = [ ];
    llama-cpp = [
      {
        # public endpoint, so it needs no api key
        url = "https://llama-cpp.ts.li7g.com/health";
        code = 200;
      }
    ];
    s3 = [
      {
        url = "https://s3.li7g.com";
        code = 403;
      }
    ];
    rtc = [
      {
        url = "https://rtc.li7g.com/livekit/jwt/healthz";
        code = 200;
      }
    ];
    s3-web = [ ];
  };
  overrides = {
    hermes-proxy = [
      {
        url = "https://hermes-proxy.li7g.com/api/status";
        code = 401;
      }
    ];
    box = [
      # {
      #   url = "https://box.li7g.com/accounts/login/?next=/";
      #   code = 200;
      # }
    ];
    tar = [
      {
        url = "https://tar.li7g.com/healthcheck";
        code = 200;
      }
    ];
    dn42 = [
      {
        url = "https://dn42.li7g.com/info.json";
        code = 200;
      }
    ];
    bird-lg = [
      {
        url = "https://bird-lg.li7g.com";
        code = 302;
      }
    ];
    hledger = [
      {
        url = "https://hledger.li7g.com";
        code = 302;
      }
    ];
    matrix = [
      {
        url = "https://matrix.li7g.com/_matrix/client/versions";
        code = 200;
      }
    ];
    matrix-auth = [
      {
        url = "https://matrix-auth.li7g.com/.well-known/openid-configuration";
        code = 200;
      }
    ];
    garage-admin = [
    ];
    frp-mtl0 = [ ];
    frp-hkg0 = [ ];
    victorialogs = [
      {
        url = "https://victorialogs.li7g.com/health";
        code = 401;
      }
    ];
    victoriametrics = [
      {
        url = "https://victoriametrics.li7g.com/health";
        code = 401;
      }
    ];
  };
  mkServiceCfg =
    name: cnameMapping:
    if cnameMapping.proxy then
      [
        {
          url = "https://${name}.li7g.com";
          code = 200;
        }
      ]
    else
      unproxiedServiceUrls.${name};
  serviceCfgs = lib.recursiveUpdate (lib.mapAttrs mkServiceCfg servicesCnameMappings) overrides;
  urlCfgs = lib.flatten (lib.mapAttrsToList (_name: cfg: cfg) serviceCfgs);
  allCodes = lib.unique (lib.lists.map (c: c.code) urlCfgs);
in
{
  assertions = [
    (
      let
        unproxiedCnameMappings = lib.attrNames (lib.filterAttrs (_: m: !m.proxy) servicesCnameMappings);
        unproxiedCfgs = lib.attrNames unproxiedServiceUrls;
        inherit (lib.lists) subtractLists;
        uncoveredCfgs = subtractLists unproxiedCnameMappings unproxiedCfgs;
        uncoveredCnameMappings = subtractLists unproxiedCfgs unproxiedCnameMappings;
      in
      {
        assertion = uncoveredCfgs == [ ] && uncoveredCnameMappings == [ ];
        message = ''
          unproxied services configurations does not match with services unproxied CNAME mappings
          uncovered configurations: ${toString uncoveredCfgs}
          uncovered CNAME mappings: ${toString uncoveredCnameMappings}
        '';
      }
    )
    (
      let
        invalidOverrides = lib.lists.subtractLists (lib.attrNames (
          lib.filterAttrs (_: m: m.proxy) servicesCnameMappings
        )) (lib.attrNames overrides);
      in
      {
        assertion = invalidOverrides == [ ];
        message = "invalid overrides: ${toString invalidOverrides}";
      }
    )
  ];

  services.prometheus.exporters.blackbox = {
    enable = true;
    listenAddress = "127.0.0.1";
    port = config.ports.prometheus-blackbox-exporter;
    configFile = yamlFormat.generate "blackbox.yml" {
      modules = lib.listToAttrs (
        map (
          code:
          lib.nameValuePair "http_${toString code}" {
            prober = "http";
            timeout = "10s";
            http = {
              valid_status_codes = [ code ];
              # Match Telegraf's default so 302 probes check the redirect itself.
              follow_redirects = false;
            };
          }
        ) allCodes
      );
    };
  };

  services.vector.promScrapes.http_probe = {
    endpoints = map (
      c:
      "http://127.0.0.1:${toString config.ports.prometheus-blackbox-exporter}/probe?module=http_${toString c.code}&target=${lib.escapeURL c.url}"
    ) urlCfgs;
    after = [ "prometheus-blackbox-exporter.service" ];
    extraRemap = ''
      parsed = parse_url!(.tags.endpoint)
      .tags.server = string!(parsed.query.target)
    '';
  };
}
