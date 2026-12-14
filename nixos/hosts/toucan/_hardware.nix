{
  pkgs,
  modulesPath,
  ...
}:
{
  imports = [ (modulesPath + "/profiles/qemu-guest.nix") ];

  boot.loader.grub = {
    enable = true;
    configurationLimit = 5;
  };
  boot.kernelModules = [ "kvm-intel" ];
  boot.initrd.availableKernelModules = [
    "ata_piix"
    "sd_mod"
    "sr_mod"
    "uhci_hcd"
    "virtio_blk"
    "virtio_net"
    "virtio_pci"
    "virtio_scsi"
  ];
  boot.tmp.useTmpfs = true;

  services.qemuGuest.enable = true;
  services.fstrim.enable = true;
  services.zswap.enable = true;
  services.udev.extraRules = ''
    ACTION=="add|change", SUBSYSTEM=="block", ENV{DEVTYPE}=="disk", KERNEL=="sd[a-z]*", ATTR{queue/scheduler}="none"
  '';

  system.nproc = 2;
  services.vector-system.diskMountPoints = [
    "/boot"
    "/nix"
    "/persist"
  ];
  services.btrfs.autoScrub = {
    enable = true;
    fileSystems = [
      "/nix"
      "/persist"
    ];
  };

  disko.devices = {
    nodev."/" = {
      fsType = "tmpfs";
      mountOptions = [
        "defaults"
        "size=1G"
        "mode=755"
      ];
    };
    disk.system = {
      type = "disk";
      device = "/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi0";
      content = {
        type = "gpt";
        partitions = {
          bios_grub = {
            priority = 0;
            size = "1M";
            type = "EF02";
          };
          boot = {
            priority = 100;
            size = "512M";
            content = {
              type = "filesystem";
              format = "ext4";
              mountpoint = "/boot";
            };
          };
          system = {
            priority = 200;
            size = "100%";
            content = {
              type = "btrfs";
              extraArgs = [
                "--force"
                "--label"
                "system"
              ];
              subvolumes =
                let
                  mountOptions = [ "compress=zstd" ];
                in
                {
                  "@nix" = {
                    mountpoint = "/nix";
                    inherit mountOptions;
                  };
                  "@swap" = {
                    mountpoint = "/swap";
                    inherit mountOptions;
                    swap.swapfile.size = "2G";
                  };
                  "@garage-meta" = {
                    mountpoint = "/var/lib/private/garage-meta";
                  };
                };
            };
          };
        };
      };
    };
    disk.data = {
      type = "disk";
      device = "/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi1";
      content = {
        type = "btrfs";
        extraArgs = [
          "--force"
          "--label"
          "data"
        ];
        subvolumes =
          let
            mountOptions = [
              "compress=zstd"
              "X-fstrim.notrim"
            ];
          in
          {
            "@persist" = {
              mountpoint = "/persist";
              inherit mountOptions;
            };
            "@var-log" = {
              mountpoint = "/var/log";
              inherit mountOptions;
            };
          };
      };
    };
  };
  fileSystems = {
    "/nix".neededForBoot = true;
    "/persist".neededForBoot = true;
    "/var/log".neededForBoot = true;
  };

  systemd.services.datadisk-grow = {
    description = "Rescan and online-resize expanding data disk (drive-scsi1)";
    after = [ "local-fs.target" ];
    path = with pkgs; [
      btrfs-progs
      coreutils
      util-linux
    ];
    serviceConfig.Type = "oneshot";
    script = ''
      set -eu
      dev="/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi1"
      [ -b "$dev" ] || exit 0
      kname=$(basename "$(readlink -f "$dev")")
      if [ -w "/sys/block/$kname/device/rescan" ]; then
        printf '1\n' > "/sys/block/$kname/device/rescan" || true
      fi
      if mountpoint -q /persist; then
        btrfs filesystem resize max /persist
      fi
    '';
  };
  systemd.timers.datadisk-grow = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "daily";
      RandomizedDelaySec = "15m";
      Persistent = true;
    };
  };
}
