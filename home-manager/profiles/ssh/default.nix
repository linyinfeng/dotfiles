{
  lib,
  pkgs,
  ...
}:

{
  programs.ssh = {
    enable = true;
    # The legacy default block only restates OpenSSH's own defaults, so keep
    # the file down to the settings that actually differ.
    enableDefaultConfig = false;
    settings."*" = {
      ControlMaster = "auto";
      ControlPath = "~/.ssh/control-master/%C";
      ControlPersist = "10m";
    };
  };

  systemd.user.tmpfiles.rules = lib.mkIf pkgs.stdenv.hostPlatform.isLinux [
    "d %h/.ssh/control-master 0700 - - -"
  ];

  # macOS has no systemd user tmpfiles; keep a placeholder so OpenSSH finds the directory.
  home.file.".ssh/control-master/.keep" = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    text = "";
  };
}
