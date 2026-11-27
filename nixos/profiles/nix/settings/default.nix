{ lib, ... }:
lib.mkMerge [
  {
    nix = {
      settings.experimental-features = [
        "nix-command"
        "flakes"
        "ca-derivations"
        "auto-allocate-uids"
      ];

      settings.auto-allocate-uids = true;

      # auto-optimise-store to decrease TBW to SSD
      settings.auto-optimise-store = true;
      optimise.automatic = lib.mkDefault true;

      settings.sandbox = true;

      settings.allowed-users = [ "@users" ];
      settings.trusted-users = [
        "root"
        "@wheel"
      ];

      settings.keep-outputs = lib.mkDefault false;
      settings.keep-derivations = lib.mkDefault false;
      settings.fallback = true;

      settings.use-xdg-base-directories = true;
    };

    nix.channel.enable = false;

    systemd.services.nix-daemon.serviceConfig = {
      Slice = "minor.slice";
      CPUWeight = "idle";
    };

    environment.global-persistence.user.directories = [ ".cache/nix" ];
  }
]
