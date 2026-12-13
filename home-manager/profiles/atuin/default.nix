{
  config,
  lib,
  pkgs,
  ...
}:
let
  secretPaths = config.home.env.secretPaths;

  atuinLogin = pkgs.writeShellApplication {
    name = "atuin-login";
    runtimeInputs = with pkgs; [
      coreutils
      config.programs.atuin.package
    ];
    text = ''
      status_output="$(LC_ALL=C atuin status 2>&1 || true)"
      need_login=false
      if [[ "$status_output" == *"session not found"* || "$status_output" == *"403 Forbidden"* ]]; then
        atuin logout || true
        need_login=true
      elif [[ "$status_output" == *"not logged in"* ]]; then
        need_login=true
      fi
      if [[ "$need_login" == true ]]; then
        atuin login \
          --username yinfeng \
          --password "$(cat "${secretPaths.atuin_password_yinfeng}")" \
          --key "" # use existing key
      fi
      atuin status
    '';
  };
in
lib.mkIf (secretPaths ? yinfeng_atuin_key) {
  programs.atuin = {
    enable = true;
    flags = [ "--disable-up-arrow" ];
    settings = {
      update_check = false;
      enter_accept = true;
      auto_sync = true;
      sync_frequency = "5m";
      sync_address = "https://atuin.li7g.com";
      key_path = secretPaths.yinfeng_atuin_key;
    };
  };

  systemd.user.services.atuin-login = lib.mkIf (secretPaths ? atuin_password_yinfeng) {
    Unit = {
      StartLimitIntervalSec = 120;
      StartLimitBurst = 5;
    };
    Service = {
      Environment = lib.mkIf config.home.env.proxy.enable config.home.env.proxy.stringEnvironment;
      ExecStart = "${atuinLogin}/bin/atuin-login";
      Type = "oneshot";
      Restart = "on-failure";
      RestartSec = "10s";
    };
    Install.WantedBy = [ "default.target" ];
  };

  home.global-persistence.directories = [ ".local/share/atuin" ];
}
