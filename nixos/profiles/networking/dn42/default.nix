{ config, lib, ... }:
let
  dn42Cfg = config.networking.dn42;
  meshCfg = config.networking.mesh;
  asThisHostCfg = dn42Cfg.autonomousSystem.thisHost;
  inherit (config.networking) hostName;
  dn42If = dn42Cfg.interfaces.dummy.name;
  inherit (config.lib.self) data;
  thisHostData = data.hosts.${hostName};
  inherit (config.networking.hostsData) indexedHosts;
  mkHostDn42Cfg = _name: hostData: {
    preferredAddressV4 = lib.elemAt hostData.dn42_addresses_v4 0;
    preferredAddressV6 = lib.elemAt hostData.dn42_addresses_v6 0;
  };
  # /etc/hosts entries: <host>.dn42.li7g.com -> dn42 addresses
  dn42HostList = lib.flatten (
    lib.mapAttrsToList (
      name: hostData:
      lib.lists.map (ip: {
        hostName = "${name}.dn42.li7g.com";
        inherit ip;
      }) (hostData.dn42_addresses_v4 ++ hostData.dn42_addresses_v6)
    ) data.hosts
  );
  peerTable = import ./_peers.nix;
  trafficControlTable = {
    "hkg0" = {
      enable = true;
      rate = "1M";
    };
    "mtl0".enable = false; # unmetered

    "nuc".enable = false; # unmetered
    "ostrich".enable = false; # behind NAT
    "parrot".enable = false; # mobile
    "toucan".enable = false; # unmetered
  };
  regionTable = {
    "hkg0" = {
      region = 52;
      country = 1344;
    };
    "mtl0" = {
      region = 42; # North America-E
      country = 1124; # Canada
    };

    "nuc" = {
      region = 52; # Asia-E (JP,CN,KR,TW,HK)
      country = 1156; # China
    };
    "ostrich" = {
      region = null; # not publicly reachable
      country = null;
    };
    # mobile devices
    "parrot" = {
      region = null;
      country = null;
    };
    "toucan" = {
      region = 42; # North America-E
      country = 1124; # Canada
    };
  };
in
lib.mkIf meshCfg.enable {
  networking.mesh = {
    interfaces.extraPatterns = [ dn42If ];
    cidrs = {
      dn42V4 = {
        family = "ipv4";
        prefix = data.dn42_v4_cidr;
      };
      dn42V6 = {
        family = "ipv6";
        prefix = data.dn42_v6_cidr;
      };
    };
    thisHost.cidrs = {
      dn42V4.preferredAddress = asThisHostCfg.preferredAddressV4;
      dn42V6.preferredAddress = asThisHostCfg.preferredAddressV6;
    };
  };
  networking.hosts = lib.foldr (
    entry: m: m // { ${entry.ip} = (m.${entry.ip} or [ ]) ++ [ entry.hostName ]; }
  ) { } dn42HostList;
  networking.dn42 = {
    enable = true;
    bgp = {
      stayrtr = {
        port = config.ports.stayrtr;
        metricPort = config.ports.stayrtr-metrics;
      };
      collector.dn42.enable = dn42Cfg.bgp.peering.peers != { };
      peering = {
        defaults = {
          localPortStart = config.ports.dn42-peer-min;
          wireguard.localPrivateKeyFile = config.sops.secrets."wireguard_private_key".path;
          trafficControl = {
            inherit (trafficControlTable.${hostName}) enable rate;
          };
        };
        peers = peerTable.${hostName} or { };
      };
      routingTable = {
        id = config.routingTables.dn42-bgp;
        priority = config.routingPolicyPriorities.dn42-bgp;
      };
      community.dn42 = {
        inherit (regionTable.${hostName}) region country;
      };
    };
    autonomousSystem = {
      dn42LowerNumber = 128; # number = 4242420128;
      cidrV4 = data.dn42_v4_cidr;
      cidrV6 = data.dn42_v6_cidr;
      hosts = lib.mapAttrs mkHostDn42Cfg indexedHosts;
      thisHost = {
        addressesV4 = thisHostData.dn42_addresses_v4;
        addressesV6 = thisHostData.dn42_addresses_v6;
        preferredAddressV4 = lib.elemAt thisHostData.dn42_addresses_v4 0;
        preferredAddressV6 = lib.elemAt thisHostData.dn42_addresses_v6 0;
      };
    };
    dns.enable = true;
    certificateAuthority.trust = true;
  };

  # bird-lg proxy
  services.bird-lg.proxy = {
    enable = true;
    listenAddresses = "[::]:${toString config.ports.bird-lg-proxy}";
  };
  # tailscale as control plane
  networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
    config.ports.bird-lg-proxy
  ];

  # wireguard
  sops.secrets."wireguard_private_key" = {
    terraformOutput = {
      enable = true;
      perHost = true;
    };
    group = "systemd-network";
    mode = "440";
    reloadUnits = [ "systemd-networkd.service" ];
  };
  networking.firewall.allowedUDPPortRanges = [
    {
      from = config.ports.dn42-peer-min;
      to = config.ports.dn42-peer-max;
    }
  ];

  # for dn42-site
  passthru.dn42TrafficControlTable = trafficControlTable;
}
