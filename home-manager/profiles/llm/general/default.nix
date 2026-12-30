{
  lib,
  pkgs,
  ...
}:
{
  imports = [
    ./_mcp.nix
  ];

  # bubblewrap is a Linux-only package and the darwin hosts share this profile
  home.packages = lib.optionals pkgs.stdenv.hostPlatform.isLinux [ pkgs.bubblewrap ];

  home.file = {
    ".agents/skills" = {
      source = ../_skills;
      recursive = true;
    };
  };

  home.global-persistence.directories = [
    ".agents"
    ".claude"
    ".continue"
    ".codebuddy"
  ];

  home.global-persistence.files = [ ".claude.json" ];
}
