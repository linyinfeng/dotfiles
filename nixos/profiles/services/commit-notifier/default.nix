{
  config,
  lib,
  pkgs,
  ...
}:
{
  services.commit-notifier = {
    enable = true;
    cron = "0 */5 * * * *";
    adminChatId = "-1001796151421";
    tokenFiles = {
      telegramBot = config.sops.secrets."telegram_bot_commit_notifier".path;
      github = config.sops.secrets."github_token_nano".path;
    };
  };
  # TODO drop once commit-notifier's NixOS module uses pkgs.gitMinimal
  systemd.services.commit-notifier.path = lib.mkForce [
    pkgs.coreutils
    pkgs.gitMinimal
  ];
  systemd.services.commit-notifier-maintenance.path = lib.mkForce [
    pkgs.coreutils
    pkgs.gitMinimal
  ];
  systemd.services.commit-notifier = {
    after = [ "nss-lookup.target" ];
    serviceConfig.LimitNOFILE = 65535;
  };
  sops.secrets."telegram_bot_commit_notifier" = {
    predefined.enable = true;
    restartUnits = [ "commit-notifier.service" ];
  };
  sops.secrets."github_token_nano" = {
    predefined.enable = true;
    restartUnits = [ "commit-notifier.service" ];
  };
}
