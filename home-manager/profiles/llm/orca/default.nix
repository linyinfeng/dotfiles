{
  lib,
  pkgs,
  ...
}:
lib.mkIf (lib.meta.availableOn pkgs.stdenv.hostPlatform pkgs.llm-agents.orca) {
  home.packages = [
    pkgs.llm-agents.orca
  ];

  home.global-persistence.directories = [
    ".orca"

    ".config/orca"
    ".local/share/orca"
  ];
}
