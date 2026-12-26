{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.frp-client;
  settingsFormat = pkgs.formats.toml { };
  transparentProxySubmodule = lib.types.submodule {
    options = {
      localPort = lib.mkOption {
        type = lib.types.port;
        description = "Local service port receiving connections with preserved client IP.";
      };
      proxyPort = lib.mkOption {
        type = lib.types.port;
        description = "Local loopback port where HAProxy accepts PROXY protocol v2 from frpc.";
      };
      remotePort = lib.mkOption {
        type = lib.types.port;
        description = "Remote port exposed on the frp server.";
      };
    };
  };
  transparentFrpProxies = lib.mapAttrsToList (name: p: {
    inherit name;
    type = "tcp";
    localIP = "127.0.0.1";
    localPort = p.proxyPort;
    inherit (p) remotePort;
    transport.proxyProtocolVersion = "v2";
  }) cfg.transparentProxies;
  commonConfig = serverSettings: {
    inherit (cfg) enable;
    role = "client";
    settings =
      serverSettings
      // {
        transport.protocol = "wss";
        auth.token = "{{ .Envs.FRP_TOKEN }}";
      }
      // cfg.settings
      // lib.optionalAttrs (cfg.settings ? proxies || transparentFrpProxies != [ ]) {
        proxies = (cfg.settings.proxies or [ ]) ++ transparentFrpProxies;
      };
    inherit (cfg) extraConfig;
    environmentFiles = [ config.sops.templates."frp-token-env".path ];
  };
in
{
  options.services.frp-client = {
    enable = lib.mkEnableOption "frp-client";
    settings = lib.mkOption {
      inherit (settingsFormat) type;
      default = { };
    };
    transparentProxies = lib.mkOption {
      type = lib.types.attrsOf transparentProxySubmodule;
      default = { };
      description = "TCP proxies forwarded with PROXY protocol v2 and terminated locally with transparent client IP preservation.";
    };
    extraConfig = lib.mkOption {
      type = lib.types.lines;
      default = "";
    };
  };
  config = {
    world.profiles.services.frp-token.enable = lib.mkDefault true;

    services.proxy-protocol-transparent.proxies = lib.mkIf cfg.enable (
      lib.mapAttrs' (
        name: p:
        lib.nameValuePair "frp-${name}" {
          listenPort = p.proxyPort;
          targetPort = p.localPort;
        }
      ) cfg.transparentProxies
    );

    services.frp.instances = {
      "nuc" = commonConfig {
        serverAddr = "frp-nuc.li7g.com";
        serverPort = 8443;
      };
      "mtl0" = commonConfig {
        serverAddr = "frp-mtl0.li7g.com";
        serverPort = 443;
      };
      "hkg0" = commonConfig {
        serverAddr = "frp-hkg0.li7g.com";
        serverPort = 443;
      };
    };
  };
}
