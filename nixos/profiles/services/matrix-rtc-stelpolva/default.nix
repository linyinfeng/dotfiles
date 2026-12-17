{ config, lib, ... }:
let
  homeserver = "mat.stelpolva.moe";
  csApiUrl = "https://mat.stelpolva.moe";
  port = config.ports.lk-jwt-service-stelpolva;
in
{
  assertions = [
    {
      assertion = config.world.profiles.services.matrix-rtc.enable;
      message = "matrix-rtc-stelpolva requires world.profiles.services.matrix-rtc to be enabled";
    }
  ];

  systemd.services.lk-jwt-service-stelpolva = {
    description = "Minimal service to issue LiveKit JWTs for MatrixRTC (${homeserver})";
    documentation = [ "https://github.com/element-hq/lk-jwt-service" ];
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    restartTriggers = [
      config.sops.templates."livekit-keys".file
      config.sops.templates."lk-jwt-stelpolva-as-registration".file
    ];
    environment = {
      LIVEKIT_URL = "wss://rtc.li7g.com/livekit/sfu";
      LIVEKIT_JWT_BIND = "127.0.0.1:${toString port}";
      LIVEKIT_KEY_FILE = "/run/credentials/lk-jwt-service-stelpolva.service/livekit-secrets";
      LIVEKIT_FULL_ACCESS_HOMESERVERS = homeserver;
      LIVEKIT_HS_SERVER_NAME = homeserver;
      LIVEKIT_CS_API_URL_OVERRIDES = "${homeserver}=${csApiUrl}";
      LIVEKIT_AS_REGISTRATION_FILE = "/run/credentials/lk-jwt-service-stelpolva.service/as-registration";
    };

    serviceConfig = {
      LoadCredential = [
        "livekit-secrets:${config.sops.templates."livekit-keys".path}"
        "as-registration:${config.sops.templates."lk-jwt-stelpolva-as-registration".path}"
      ];
      ExecStart = lib.getExe config.services.lk-jwt-service.package;
      DynamicUser = true;
      LockPersonality = true;
      MemoryDenyWriteExecute = true;
      ProtectClock = true;
      ProtectControlGroups = true;
      ProtectHostname = true;
      ProtectKernelLogs = true;
      ProtectKernelModules = true;
      ProtectKernelTunables = true;
      PrivateDevices = true;
      PrivateMounts = true;
      PrivateUsers = true;
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
      ];
      RestrictNamespaces = true;
      RestrictRealtime = true;
      ProtectHome = true;
      SystemCallArchitectures = "native";
      SystemCallFilter = [
        "@system-service"
        "~@privileged"
        "~@resources"
      ];
      Restart = "on-failure";
      RestartSec = 5;
      UMask = "077";
    };
  };

  services.livekit.settings.webhook.urls = [
    "http://127.0.0.1:${toString port}/sfu_webhook"
  ];

  services.nginx.virtualHosts."rtc.*".locations."^~ /livekit/jwt-stelpolva/" = {
    proxyPass = "http://127.0.0.1:${toString port}/";
  };

  sops.templates."lk-jwt-stelpolva-as-registration".content = ''
    as_token: ${config.sops.placeholder."lk_jwt_stelpolva_appservice_as_token"}
    hs_token: ${config.sops.placeholder."lk_jwt_stelpolva_appservice_hs_token"}
  '';

  sops.secrets = {
    "livekit_api_secret".restartUnits = [ "lk-jwt-service-stelpolva.service" ];
    "lk_jwt_stelpolva_appservice_as_token" = {
      terraformOutput.enable = true;
      restartUnits = [ "lk-jwt-service-stelpolva.service" ];
    };
    "lk_jwt_stelpolva_appservice_hs_token" = {
      terraformOutput.enable = true;
      restartUnits = [ "lk-jwt-service-stelpolva.service" ];
    };
  };
}
