{
  lib,
  pkgs,
  ...
}:
lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
  # TODO: switch to a flake input / nixpkgs package once crychic stabilizes.
  # Track the `canary` branch, which CI only advances after pushing `.#crychic`
  # to `crychic.cachix.org`, and accept the flake's `nixConfig` so that cache
  # is used without prompting.
  home.shellAliases = {
    crychic = "nix run --refresh --accept-flake-config github:crychic-dev/crychic/canary --";
  };

  # Crychic uses nsgo's app ID (`crychic.moe`) for XDG directories.
  # Secrets (pickle key, proxy/translation credentials) go through
  # org.freedesktop.secrets, already persisted by gnome-keyring.
  home.global-persistence.directories = [
    ".config/crychic.moe"
    ".local/share/crychic.moe"
  ];
}
