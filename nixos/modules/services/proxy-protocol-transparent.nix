{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.proxy-protocol-transparent;

  proxySubmodule = lib.types.submodule {
    options = {
      listenAddress = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1";
        description = "Local address on which HAProxy accepts PROXY protocol v2 connections.";
      };
      listenPort = lib.mkOption {
        type = lib.types.port;
        description = "Local port on which HAProxy accepts PROXY protocol v2 connections.";
      };
      targetPort = lib.mkOption {
        type = lib.types.port;
        description = "Local backend service port receiving connections with preserved client IP.";
      };
      targetIPv4 = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1";
        description = "IPv4 target address for forwarded IPv4 clients.";
      };
      targetIPv6 = lib.mkOption {
        type = lib.types.str;
        default = "::1";
        description = "IPv6 target address for forwarded IPv6 clients.";
      };
      timeoutConnect = lib.mkOption {
        type = lib.types.str;
        default = "10s";
        description = "HAProxy backend connect timeout.";
      };
      timeoutClient = lib.mkOption {
        type = lib.types.str;
        default = "1h";
        description = "HAProxy client inactivity timeout.";
      };
      timeoutServer = lib.mkOption {
        type = lib.types.str;
        default = "1h";
        description = "HAProxy server inactivity timeout.";
      };
    };
  };

  renderProxyConfig = name: p: ''
    frontend ${name}
      bind ${p.listenAddress}:${toString p.listenPort} accept-proxy
      timeout client ${p.timeoutClient}
      acl is_ipv4 src 0.0.0.0/0
      acl is_ipv6 src ::/0
      use_backend ${name}_v4 if is_ipv4
      use_backend ${name}_v6 if is_ipv6

    backend ${name}_v4
      timeout connect ${p.timeoutConnect}
      timeout server ${p.timeoutServer}
      server target ${p.targetIPv4}:${toString p.targetPort} source 0.0.0.0 usesrc clientip

    backend ${name}_v6
      timeout connect ${p.timeoutConnect}
      timeout server ${p.timeoutServer}
      server target [${p.targetIPv6}]:${toString p.targetPort} source [::] usesrc clientip
  '';

  haproxyCfg = pkgs.writeTextFile {
    name = "proxy-protocol-transparent-haproxy.cfg";
    text = ''
      global
        maxconn 1024

      defaults
        mode tcp

      ${lib.concatMapStringsSep "\n" (name: renderProxyConfig name cfg.proxies.${name}) (
        lib.attrNames cfg.proxies
      )}
    '';
    checkPhase = ''
      ${lib.getExe cfg.package} -c -f "$target"
    '';
  };
in
{
  options.services.proxy-protocol-transparent = {
    enable = lib.mkEnableOption "transparent PROXY protocol v2 proxy" // {
      default = cfg.proxies != { };
      defaultText = lib.literalExpression "config.services.proxy-protocol-transparent.proxies != { }";
    };

    package = lib.mkPackageOption pkgs "haproxy" { };

    routingTable = lib.mkOption {
      type = lib.types.int;
      default = config.routingTables.proxy-protocol-transparent;
      defaultText = lib.literalExpression "config.routingTables.proxy-protocol-transparent";
      description = "Routing table ID used to route transparent proxy return traffic back to loopback.";
    };

    rulePriority = lib.mkOption {
      type = lib.types.int;
      default = config.routingPolicyPriorities.proxy-protocol-transparent;
      defaultText = lib.literalExpression "config.routingPolicyPriorities.proxy-protocol-transparent";
      description = "Policy routing rule priority for transparent proxy loopback return traffic.";
    };

    proxies = lib.mkOption {
      type = lib.types.attrsOf proxySubmodule;
      default = { };
      description = "PROXY protocol v2 listeners that spoof the original client IP toward local services.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.systemd.network.enable;
        message = "services.proxy-protocol-transparent requires systemd.network.enable for loopback policy routing";
      }
    ];

    systemd.network.config.routeTables = {
      proxy-protocol-transparent = cfg.routingTable;
    };

    systemd.network.networks."80-lo" = {
      matchConfig = {
        Name = "lo";
      };
      routes = [
        {
          Destination = "0.0.0.0/0";
          Type = "local";
          Table = cfg.routingTable;
        }
        {
          Destination = "::/0";
          Type = "local";
          Table = cfg.routingTable;
        }
      ];
      routingPolicyRules = [
        {
          Family = "ipv4";
          From = "127.0.0.0/8";
          Priority = cfg.rulePriority;
          Table = cfg.routingTable;
        }
        {
          Family = "ipv6";
          From = "::1/128";
          Priority = cfg.rulePriority;
          Table = cfg.routingTable;
        }
      ];
    };

    networking.mesh.ipsec.ignoreRoutingTables = [ cfg.routingTable ];

    networking.firewall.extraReversePathFilterRules = lib.mkIf config.networking.nftables.enable ''
      iifname "lo" ip daddr 127.0.0.0/8 accept
      iifname "lo" ip6 daddr ::1/128 accept
    '';

    systemd.services.proxy-protocol-transparent = {
      description = "Transparent PROXY protocol v2 proxy";
      after = [ "network.target" ];
      wantedBy = [ "multi-user.target" ];
      restartTriggers = [ haproxyCfg ];
      serviceConfig = {
        Type = "notify";
        ExecStart = "${lib.getExe cfg.package} -Ws -f ${haproxyCfg}";
        KillMode = "mixed";
        SuccessExitStatus = "143";
        Restart = "on-failure";
        DynamicUser = true;
        AmbientCapabilities = [ "CAP_NET_ADMIN" ];
        CapabilityBoundingSet = [ "CAP_NET_ADMIN" ];
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectControlGroups = true;
      };
    };
  };
}
