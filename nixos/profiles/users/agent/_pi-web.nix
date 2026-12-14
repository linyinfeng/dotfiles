{ config, pkgs, ... }:
let
  inherit (config.lib) personalOidc;
  inherit (config) ports;
  runtimeInputs =
    (with pkgs; [
      pkgs.nodejs
      pkgs.python3
      pkgs.gnumake
      pkgs.gcc
    ])
    ++ config.home-manager.users.agent.programs.pi-coding-agent.extraPackages;
  piWeb = pkgs.writeShellApplication {
    name = "pi-web";
    inherit runtimeInputs;
    text = ''
      set -euo pipefail
      ST="''${STATE_DIRECTORY:-$HOME/.local/state/pi-web}"
      mkdir -p "$ST"
      cd "$ST"
      if [ ! -d node_modules/@jmfederico/pi-web ]; then
        [ -f package.json ] || echo '{"name":"pi-web","private":true}' > package.json
        echo "pi-web-service: installing pi-web into $ST ..."
        npm install @jmfederico/pi-web
      fi
      echo "pi-web-service: starting pi-web ..."
      exec node node_modules/@jmfederico/pi-web/dist/server/index.js
    '';
  };

  piWebSessiond = pkgs.writeShellApplication {
    name = "pi-web-sessiond";
    inherit runtimeInputs;
    text = ''
      set -euo pipefail
      ST="''${STATE_DIRECTORY:-$HOME/.local/state/pi-web}"
      mkdir -p "$ST"
      cd "$ST"
      if [ ! -d node_modules/@jmfederico/pi-web ]; then
        [ -f package.json ] || echo '{"name":"pi-web","private":true}' > package.json
        echo "pi-web-sessiond: installing pi-web into $ST ..."
        npm install @jmfederico/pi-web
      fi
      echo "pi-web-sessiond: starting session daemon ..."
      exec node node_modules/@jmfederico/pi-web/dist/server/sessiond.js
    '';
  };
in
{
  home-manager.users.agent = { osConfig, lib, ... }: {
    systemd.user.services.pi-web = {
      Unit = {
        Description = "PI WEB — web UI for the Pi coding agent";
        After = [
          "network-online.target"
          "pi-web-sessiond.service"
        ];
        Wants = [
          "network-online.target"
          "pi-web-sessiond.service"
        ];
      };
      Service = {
        ExecStart = lib.getExe piWeb;
        Restart = "on-failure";
        RestartSec = "5";
        StateDirectory = "pi-web";
        Environment = lib.mkIf osConfig.networking.fw-proxy.enable osConfig.networking.fw-proxy.stringEnvironment;
      };
      Install = {
        WantedBy = [ "default.target" ];
      };
    };

    systemd.user.services.pi-web-sessiond = {
      Unit = {
        Description = "PI WEB — session daemon";
        After = [ "network-online.target" ];
        Wants = [ "network-online.target" ];
      };
      Service = {
        ExecStart = lib.getExe piWebSessiond;
        Restart = "on-failure";
        RestartSec = "5";
        StateDirectory = "pi-web";
        Environment = lib.mkIf osConfig.networking.fw-proxy.enable osConfig.networking.fw-proxy.stringEnvironment;
      };
      Install = {
        WantedBy = [ "default.target" ];
      };
    };

    home.file.".config/pi-web/config.json".text = builtins.toJSON {
      host = "::1";
      port = config.ports.pi-web;
      allowedHosts = true;
    };
  };

  services.nginx = {
    appendHttpConfig = ''
      map "$host:$server_port" $pi_web_authority {
        default "";
        "pi-web.li7g.com:${toString ports.https-alternative}" "pi-web.li7g.com:${toString ports.https-alternative}";
        "pi-web.li7g.com:${toString ports.https}" "pi-web.li7g.com";
        "pi-web.ts.li7g.com:${toString ports.https}" "pi-web.ts.li7g.com";
      }
    '';
    virtualHosts."pi-web.*" = {
      forceSSL = true;
      inherit (config.security.acme.tfCerts."li7g_com".nginxSettings) sslCertificate sslCertificateKey;
      extraConfig = ''
        if ($pi_web_authority = "") { return 421; }
      '';
      locations = personalOidc.nginxLocations "$pi_web_authority" // {
        "/" = {
          proxyPass = "http://[::1]:${toString ports.pi-web}";
          # pi-web serves websockets (session events / terminal sockets)
          proxyWebsockets = true;
          extraConfig = ''
            ${personalOidc.authRequest}
            ${personalOidc.loginRedirect}
          '';
        };
      };
    };
  };
}
