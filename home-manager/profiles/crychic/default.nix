{
  lib,
  pkgs,
  ...
}:
lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
  # TODO: switch to a flake input / nixpkgs package once crychic stabilizes.
  home.shellAliases = {
    crychic = "nix run --refresh github:crychic-dev/crychic --";
  };

  # Crychic uses nsgo's app ID (`crychic.moe`) for XDG directories.
  # Secrets (pickle key, proxy/translation credentials) go through
  # org.freedesktop.secrets, already persisted by gnome-keyring.
  home.global-persistence.directories = [
    ".config/crychic.moe"
    ".local/share/crychic.moe"
  ];
}
