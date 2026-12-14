{
  config,
  pkgs,
  lib,
  ...
}:
let
  inherit (config.lib) personalOidc;
  inherit (config) ports;
  repoName = "hledger-journal";
in
{
  world.profiles.services.personal-oidc.enable = lib.mkDefault true;

  services.hledger-web = {
    enable = true;
    baseUrl = lib.mkDefault "https://hledger.li7g.com";
    allow = "view";
    port = config.ports.hledger-web;
    extraOptions = [
      "--infer-equity"
      "--verbose-tags"
    ];
    journalFiles = [ "hledger-journal/main.journal" ];
  };
  systemd.services.hledger-web-fetch = {
    script = ''
      token=$(cat "$CREDENTIALS_DIRECTORY/token")
      if [ ! -d "${repoName}" ]; then
        git clone "https://-:$token@github.com/linyinfeng/${repoName}.git" "${repoName}"
      fi
      cd "${repoName}"
      git remote set-url origin "https://-:$token@github.com/linyinfeng/${repoName}.git"
      while true; do
        set +e
        git fetch origin
        git reset --hard origin/main
        set -e
        sleep 60
      done
    '';
    path = with pkgs; [ gitMinimal ];
    serviceConfig = {
      User = config.users.users.hledger.name;
      Group = config.users.groups.hledger.name;
      WorkingDirectory = config.services.hledger-web.stateDir;
      LoadCredential = [ "token:${config.sops.secrets."github_token_hledger".path}" ];
    };
    before = [ "hledger-web.service" ];
    requiredBy = [ "hledger-web.service" ];
  };
  services.nginx = {
    appendHttpConfig = ''
      map "$host:$server_port" $hledger_authority {
        default "";
        "hledger.li7g.com:${toString ports.https}" "hledger.li7g.com";
        "hledger.ts.li7g.com:${toString ports.https}" "hledger.ts.li7g.com";
      }
    '';
    virtualHosts."hledger.*" = {
      forceSSL = true;
      inherit (config.security.acme.tfCerts."li7g_com".nginxSettings) sslCertificate sslCertificateKey;
      extraConfig = ''
        if ($hledger_authority = "") { return 421; }
      '';
      locations = personalOidc.nginxLocations "$hledger_authority" // {
        "/" = {
          proxyPass = "http://127.0.0.1:${toString ports.hledger-web}";
          extraConfig = ''
            ${personalOidc.authRequest}
            ${personalOidc.loginRedirect}
          '';
        };
      };
    };
  };
  sops.secrets."github_token_hledger" = {
    predefined.enable = true;
    restartUnits = [ "hledger-web-fetch.service" ];
  };
  services.restic.backups.b2.paths = [ "/var/lib/hledger" ];
}
