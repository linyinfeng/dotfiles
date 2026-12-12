{
  config,
  lib,
  ...
}:
let
  btrfsSubvol =
    device: subvol: extraConfig:
    lib.mkMerge [
      {
        inherit device;
        fsType = "btrfs";
        options = [
          "subvol=${subvol}"
          "compress=zstd"
        ];
      }
      extraConfig
    ];

  mainDevice = "/dev/disk/by-uuid/9f227a19-d570-449f-b4cb-0eecc5b2d227";
  btrfsSubvolMain = btrfsSubvol mainDevice;
in
{
  config = lib.mkMerge [
    {
      world.suites.overseaServer.enable = true;

      # keep-sorted start
      world.profiles = {
        programs.tg-send.enable = true;
        services = {
          bird-lg.enable = true;
          commit-notifier.enable = true;
          dn42-site.enable = true;
          dot-tar.enable = true;
          dotfiles-update-trigger.enable = true;
          frp-server.enable = true;
          gitlab-runner-sicp.enable = true;
          hledger-web.enable = true;
          http-test.enable = true;
          maddy.enable = true;
          mastodon.enable = true;
          matrix.enable = true;
          nuc-proxy.enable = true;
          oranc.enable = true;
          pastebin.enable = true;
          pgp-public-key-web.enable = true;
          portal-server.enable = true;
          postgresql.enable = true;
          prebuilt-zip.enable = true;
          static-file-hosting.enable = true;
          vaultwarden.enable = true;
          vector-http.enable = true;
          well-known.enable = true;
        };
        virtualization.podman.enable = true;
      };
      # keep-sorted end

      services.nuc-proxy.virtualHosts = [
        "hermes-proxy.li7g.com"
        "nuc-proxy.*"
      ];
    }

    {
      boot.loader.grub = {
        enable = true;
        device = "/dev/xvda";
      };
      boot.initrd.availableKernelModules = [
        "ata_piix"
        "uhci_hcd"
        "sr_mod"
        "xen_blkfront"
      ];

      boot.tmp.useTmpfs = true;
      environment.global-persistence.enable = true;
      environment.global-persistence.root = "/persist";

      services.btrfs.autoScrub = {
        enable = true;
        fileSystems = [ mainDevice ];
      };

      fileSystems."/" = {
        device = "tmpfs";
        fsType = "tmpfs";
        options = [
          "defaults"
          "size=2G"
          "mode=755"
        ];
      };
      fileSystems."/persist" = btrfsSubvolMain "@persist" { neededForBoot = true; };
      fileSystems."/var/log" = btrfsSubvolMain "@var-log" { neededForBoot = true; };
      fileSystems."/nix" = btrfsSubvolMain "@nix" { neededForBoot = true; };
      fileSystems."/swap" = btrfsSubvolMain "@swap" { };
      fileSystems."/var/lib/postgresql" = {
        device = mainDevice;
        fsType = "btrfs";
        options = [ "subvol=@postgresql" ];
      };
      fileSystems."/boot" = {
        device = "/dev/disk/by-uuid/4a186796-5865-4b47-985c-9354adec09a4";
        fsType = "ext4";
      };
      services.vector-system.diskMountPoints = [
        "/boot" # ext4
        "/nix" # btrfs main pool
      ];
      services.zswap.enable = true;
      swapDevices = [ { device = "/swap/swapfile"; } ];

      system.nproc = 4;

      services.postgresql.settings = {
        shared_buffers = "512MB";
        effective_cache_size = "1536MB";
        work_mem = "8MB";
        maintenance_work_mem = "128MB";
        wal_buffers = "16MB";
        max_wal_size = "2GB";
        min_wal_size = "512MB";
      };
    }

    (lib.mkIf (!config.system.is-vm) {
      environment.etc."systemd/network/45-enX0.network".source = config.sops.templates."enX0".path;
      sops.secrets."mtl0_network_address" = {
        predefined.enable = true;
        reloadUnits = [ "systemd-networkd.service" ];
      };
      sops.secrets."mtl0_network_subnet" = {
        predefined.enable = true;
        reloadUnits = [ "systemd-networkd.service" ];
      };
      sops.secrets."mtl0_network_gateway" = {
        predefined.enable = true;
        reloadUnits = [ "systemd-networkd.service" ];
      };
      sops.templates."enX0" = {
        content = ''
          [Match]
          Name=enX0

          [Network]
          Address=${config.sops.placeholder."mtl0_network_address"}/${
            config.sops.placeholder."mtl0_network_subnet"
          }
          Gateway=${config.sops.placeholder."mtl0_network_gateway"}
          DNS=8.8.8.8 8.8.4.4

          Tunnel=he-ipv6
        '';
        owner = "systemd-network";
      };

      # HE Tunnel
      environment.etc."systemd/network/50-he-ipv6.netdev".source =
        config.sops.templates."he-ipv6-netdev".path;
      sops.templates."he-ipv6-netdev" = {
        content = ''
          [NetDev]
          Name=he-ipv6
          Kind=sit
          MTUBytes=1480

          [Tunnel]
          Remote=216.66.38.58
          Local=${config.sops.placeholder."mtl0_network_address"}
          TTL=255
        '';
        owner = "systemd-network";
      };
      systemd.network.networks."50-he-ipv6" = {
        matchConfig = {
          Name = "he-ipv6";
        };
        address = [ "2001:470:1c:4ff::2/64" ];
        routes = [ { Gateway = "::"; } ];
      };
    })

    # topology
    {
      topology.self.interfaces = {
        enX0 = {
          network = "internet";
          renderer.hidePhysicalConnections = config.topology.tidy;
          physicalConnections = [
            (config.lib.topology.mkConnection "internet" "*")
          ];
        };
        he-ipv6 = {
          network = "internet";
          renderer.hidePhysicalConnections = config.topology.tidy;
          physicalConnections = [
            (config.lib.topology.mkConnection "internet" "*")
          ];
        };
      };
    }

    # stateVersion
    { system.stateVersion = "26.05"; }
  ];
}
