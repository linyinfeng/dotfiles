{
  config,
  lib,
  pkgs,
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

  mainDevice = "/dev/disk/by-uuid/8b982fe4-1521-4a4d-aafc-af22c3961093";
  btrfsSubvolMain = btrfsSubvol mainDevice;
  btrfsSubvolMobile = btrfsSubvol "/dev/mapper/crypt-mobile";
in
{
  imports = [
    ./_minecraft-unmanaged
    ./_steam
    ./_home-assistant
  ];

  config = lib.mkMerge [
    {
      world = {
        profiles = {
          boot.binfmt.enable = true;
          i18n.input-method.enable = true;
          networking = {
            behind-fw.enable = true;
            fw-proxy.enable = true;
            network-manager.enable = true;
          };
          nix = {
            hydra-builder.enable = true;
            nixbuild.enable = true;
          };
          programs = {
            service-mail.enable = true;
            tg-send.enable = true;
          };
          security = {
            tpm.enable = true;
          };
          services = {
            acme.enable = true;
            cache-overlay.enable = true;
            forgejo.enable = true;
            frp-server.enable = true;
            fw-proxy-subscription.enable = true;
            gnome-keyring.enable = true;
            godns.enable = true;
            hydra.enable = true;
            jellyfin.enable = true;
            nginx.enable = true;
            postgresql.enable = true;
            samba.enable = true;
            sicp-staging.enable = true;
            teamspeak.enable = true;
            transmission.enable = true;
            tsukkomi.enable = true;
            vlmcsd.enable = true;
          };
          users = {
            agent.enable = true;
            yinfeng.enable = true;
          };
        };
        suites = {
          bare-metal.enable = true;
          development.enable = true;
          server.enable = true;
          virtualization.enable = true;
        };
      };
    }

    {
      boot.loader = {
        efi.canTouchEfiVariables = true;
        systemd-boot.enable = true;
      };
      hardware.enableRedistributableFirmware = true;

      environment.global-persistence.enable = true;
      environment.global-persistence.root = "/persist";

      systemd.settings.Manager.RuntimeWatchdogSec = "60s";

      # TODO: drop when nixpkgs hydra bundles nix >= 2.53
      # match the nix bundled by hydra so evaluator/queue-runner see the same version
      nix.package = lib.mkForce pkgs.hydra.passthru.nix;

      services.fstrim.enable = true;
      services.btrfs.autoScrub = {
        enable = true;
        fileSystems = [
          mainDevice
          "/dev/mapper/crypt-mobile"
        ];
      };

      synchronize.users.yinfeng.enable = true;

      home-manager.users.yinfeng =
        { ... }:
        {
          world.users.yinfeng.common.enable = true;
          world.suites.nonGraphical.enable = true;
        };

      boot.initrd.availableKernelModules = [
        "xhci_pci"
        "thunderbolt"
        "vmd"
        "ahci"
        "nvme"
        "usbhid"
        "uas"
        "sd_mod"
      ];
      boot.kernelModules = [ "kvm-intel" ];
      boot.extraModprobeConfig = ''
        options kvm-intel nested=1
      '';
      boot.initrd.luks.devices = {
        crypt-mobile = {
          device = "/dev/disk/by-uuid/b456f27c-b0a1-4b1e-8f2b-91f1826ae51c";
          allowDiscards = true;
        };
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
      boot.tmp = {
        # CI builds requires a lot of space
        useTmpfs = false;
        cleanOnBoot = true;
      };
      fileSystems."/nix" = btrfsSubvolMain "@nix" { neededForBoot = true; };
      fileSystems."/persist" = btrfsSubvolMain "@persist" { neededForBoot = true; };
      fileSystems."/var/log" = btrfsSubvolMain "@var-log" { neededForBoot = true; };
      fileSystems."/swap" = btrfsSubvolMain "@swap" { };
      fileSystems."/tmp" = btrfsSubvolMain "@tmp" { };
      fileSystems."/var/lib/postgresql" = {
        device = mainDevice;
        fsType = "btrfs";
        options = [ "subvol=@postgresql" ];
      };
      fileSystems."/boot" = {
        device = "/dev/disk/by-uuid/C9A4-3DE6";
        fsType = "vfat";
        options = [
          "gid=wheel"
          "dmask=007"
          "fmask=117"
        ];
      };
      services.zswap.enable = true;
      swapDevices = [ { device = "/swap/swapfile"; } ];
      fileSystems."/var/lib/transmission" = btrfsSubvolMobile "@bittorrent" { };
      fileSystems."/media/data" = btrfsSubvolMobile "@data" { };
      services.vector-system.diskMountPoints = [
        "/boot" # vfat
        "/media/data" # btrfs mobile pool
        "/nix" # btrfs main pool
      ];

      system.nproc = 8;
    }

    # godns
    {
      services.godns-multi = {
        ipv4.settings = {
          domains = [
            {
              domain_name = "li7g.com";
              sub_domains = [ "nuc" ];
            }
          ];
          ip_type = "IPv4";
          ip_urls = [
            "https://ipecho.net/plain"
            "https://api-ipv4.ip.sb/ip"
          ];
        };
        ipv6.settings = {
          domains = [
            {
              domain_name = "li7g.com";
              sub_domains = [ "nuc" ];
            }
          ];
          ip_type = "IPv6";
          ipv6_urls = [
            "https://ipecho.net/plain"
            "https://api-ipv6.ip.sb/ip"
          ];
        };
      };
    }

    # nginx
    {
      services.nginx = {
        # The https-alternative stream proxy forwards to https-internal (9443);
        # keep redirects relative so nginx does not leak :9443 in Location headers.
        appendHttpConfig = ''
          absolute_redirect off;
        '';
        defaultListen = [
          {
            addr = "0.0.0.0";
            port = config.ports.http;
            ssl = false;
          }
          {
            addr = "0.0.0.0";
            port = config.ports.https;
            ssl = true;
          }
          {
            addr = "0.0.0.0";
            port = config.ports.http-alternative;
            ssl = false;
          }
          # reached only through the ports.https-alternative split below
          {
            addr = "127.0.0.1";
            port = config.ports.https-internal;
            ssl = true;
          }
          {
            addr = "[::]";
            port = config.ports.http;
            ssl = false;
          }
          {
            addr = "[::]";
            port = config.ports.https;
            ssl = true;
          }
          {
            addr = "[::]";
            port = config.ports.http-alternative;
            ssl = false;
          }
          {
            addr = "[::1]";
            port = config.ports.https-internal;
            ssl = true;
          }
        ];
        # builders reach the queue runner through ports.https-alternative: its own
        # SNI goes to gRPC, everything else to the ports.https-internal http listener
        streamConfig = ''
          map $ssl_preread_server_name $hydra_queue_runner {
            hydra-runner.li7g.com  [::1]:${toString config.ports.hydra-grpc};
            default                127.0.0.1:${toString config.ports.https-internal};
          }
          server {
            listen ${toString config.ports.https-alternative};
            listen [::]:${toString config.ports.https-alternative};
            ssl_preread on;
            proxy_pass $hydra_queue_runner;
          }
        '';
      };
      networking.firewall.allowedTCPPorts = with config.ports; [
        http-alternative
        https-alternative
      ];
      networking.firewall.allowedUDPPorts = with config.ports; [ https-alternative ];
    }

    # topology
    {
      topology.self.interfaces.enp88s0 = {
        network = "home";
        physicalConnections = [
          (config.lib.topology.mkConnection "home-room-switch" "lan2")
        ];
      };
    }

    # stateVersion
    { system.stateVersion = "26.05"; }
  ];
}
