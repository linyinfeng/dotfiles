{
  config,
  lib,
  pkgs,
  ...
}:
let
  name = "agent";
  uid = config.ids.uids.${name};
  homeDirectory = "/home/${name}";
  groupNameIfPresent = config.lib.self.groupNameIfPresent config;
in
{
  imports = [
    ./_filebrowser.nix
    ./_pi-web.nix
    ./_hermes-web.nix
  ];

  world.profiles.development.llm-keys.enable = lib.mkDefault true;
  world.profiles.services.personal-oidc.enable = lib.mkDefault true;
  users.users.${name} = {
    inherit uid;
    isNormalUser = true;
    shell = pkgs.bash;
    home = homeDirectory;
    createHome = false;
    group = name;
    linger = true;
    extraGroups =
      with config.users.groups;
      [
        users.name
        keys.name
        llm.name
      ]
      ++ groupNameIfPresent "nix-access-tokens"
      ++ groupNameIfPresent "tg-send";
    openssh.authorizedKeys.keyFiles = config.users.users.root.openssh.authorizedKeys.keyFiles;
  };
  users.groups.${name}.gid = uid; # use private group
  nix.settings.allowed-users = [ name ];
  environment.global-persistence.directories = [
    {
      directory = homeDirectory;
      user = name;
      group = name;
      mode = "0700";
    }
  ]; # persist the whole home directory
  systemd.services."home-manager-agent" = {
    after = [ "home-agent.mount" ];
    requires = [ "home-agent.mount" ];
  };
  sops.secrets."telegram_bot_team" = {
    predefined.enable = true;
    restartUnits = [ ];
  };
  sops.templates.hermes-team-telegram = {
    owner = name;
    content = ''
      TELEGRAM_BOT_TOKEN=${config.sops.placeholder.telegram_bot_team}
    '';
    # TODO: Restart the user gateway automatically when the token rotates.
    restartUnits = [ ];
  };
  home-manager.users.${name} =
    { lib, ... }:
    {
      programs.antigravity-cli.daemon.enable = true;

      programs.hermes-team = {
        github.poll = true;
        telegram = {
          envFile = config.sops.templates.hermes-team-telegram.path;
          userId = 148111617;
          topicIds = {
            secretary = 202615;
            maintainer = 202616;
            ops = 202617;
            team-maintainer = 202618;
          };
        };
        webhook.port = config.ports.hermes-team-webhook;
      };

      world = {
        profiles = {
          git.enable = lib.mkDefault true;
          llm = {
            antigravity.enable = lib.mkDefault true;
            general.enable = lib.mkDefault true;
            hermes.enable = true;
            pi.enable = lib.mkDefault true;
            qoder-cli-cn.enable = lib.mkDefault true;
          };
          shells.enable = lib.mkDefault true;
          vscode-server.enable = lib.mkDefault true;
          xdg-dirs.enable = lib.mkDefault true;
        };
        suites.base.enable = lib.mkDefault true;
      };

      programs.git = {
        settings = {
          user.name = "Nano";
          user.email = "nano@linyinfeng.com";
          # no signing key on this machine; override shared git profile
          commit.gpgSign = lib.mkForce false;
        };
      };

      programs.bash = {
        enable = true;
        bashrcExtra = ''
          source enable-proxy
        '';
      };
    };
}
