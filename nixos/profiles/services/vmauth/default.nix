{
  config,
  lib,
  pkgs,
  ...
}:
let
  vmEnabled = config.services.victoriametrics.enable;
  vlEnabled = config.services.victorialogs.enable;
  vmUpstream = "http://127.0.0.1:${toString config.ports.victoriametrics}";
  vlUpstream = "http://127.0.0.1:${toString config.ports.victorialogs}";

  vmUsers = ''
    - name: victoriametrics-write
      bearer_token: "${config.sops.placeholder."victoriametrics_write_token"}"
      url_map:
        - src_hosts:
            - 'victoriametrics\..*'
          src_paths:
            - '/api/v1/write'
          url_prefix: '${vmUpstream}'
    - name: victoriametrics-read
      bearer_token: "${config.sops.placeholder."victoriametrics_read_token"}"
      url_map:
        - src_hosts:
            - 'victoriametrics\..*'
          src_paths:
            - '/health'
            - '/api/v1/(query|query_range|query_exemplars|series|labels|metadata|rules|alerts|format_query|parse_query)'
            - '/api/v1/label/[^/]+/values'
            - '/api/v1/status/(buildinfo|tsdb|active_queries|top_queries)'
            - '/api/v1/export(/.*)?'
            - '/prometheus/api/v1/(query|query_range|query_exemplars|series|labels|metadata|rules|alerts|format_query|parse_query)'
            - '/prometheus/api/v1/label/[^/]+/values'
            - '/prometheus/api/v1/status/(buildinfo|tsdb|active_queries|top_queries)'
          url_prefix: '${vmUpstream}'
  '';

  vlUsers = ''
    - name: victorialogs-write
      bearer_token: "${config.sops.placeholder."victorialogs_write_token"}"
      url_map:
        - src_hosts:
            - 'victorialogs\..*'
          src_paths:
            - '/insert/jsonline'
          url_prefix: '${vlUpstream}'
    - name: victorialogs-read
      bearer_token: "${config.sops.placeholder."victorialogs_read_token"}"
      url_map:
        - src_hosts:
            - 'victorialogs\..*'
          src_paths:
            - '/health'
            - '/select/logsql/.*'
          url_prefix: '${vlUpstream}'
  '';

  authUsersYaml = lib.concatStrings (
    lib.optional vmEnabled vmUsers ++ lib.optional vlEnabled vlUsers
  );
in
{
  sops.templates."vmauth-auth.yml".content = ''
    users:
    ${lib.concatMapStringsSep "\n" (line: "  " + line) (
      lib.filter (line: line != "") (lib.splitString "\n" authUsersYaml)
    )}
  '';

  sops.secrets = lib.mkMerge [
    (lib.mkIf vmEnabled {
      victoriametrics_write_token = {
        terraformOutput.enable = true;
        restartUnits = [ "vmauth.service" ];
      };
      victoriametrics_read_token = {
        terraformOutput.enable = true;
        restartUnits = [ "vmauth.service" ];
      };
    })
    (lib.mkIf vlEnabled {
      victorialogs_write_token = {
        terraformOutput.enable = true;
        restartUnits = [ "vmauth.service" ];
      };
      victorialogs_read_token = {
        terraformOutput.enable = true;
        restartUnits = [ "vmauth.service" ];
      };
    })
  ];

  systemd.services.vmauth = {
    description = "VictoriaMetrics auth proxy";
    wantedBy = [ "multi-user.target" ];
    after = [
      "network.target"
    ]
    ++ lib.optional vmEnabled "victoriametrics.service"
    ++ lib.optional vlEnabled "victorialogs.service";
    restartTriggers = [ config.sops.templates."vmauth-auth.yml".file ];
    serviceConfig = {
      ExecStart = lib.escapeShellArgs [
        "${pkgs.victoriametrics}/bin/vmauth"
        "-auth.config=%d/auth.yml"
        "-httpListenAddr=127.0.0.1:${toString config.ports.vmauth}"
        "-httpInternalListenAddr=127.0.0.1:${toString config.ports.vmauth-internal}"
        "-responseTimeout=10m"
        "-memory.allowedPercent=5"
      ];
      DynamicUser = true;
      LoadCredential = [ "auth.yml:${config.sops.templates."vmauth-auth.yml".path}" ];
      Restart = "on-failure";
      RestartSec = 1;
      LimitNOFILE = 65536;

      DeviceAllow = [ "/dev/null rw" ];
      DevicePolicy = "strict";
      LockPersonality = true;
      MemoryDenyWriteExecute = true;
      NoNewPrivileges = true;
      PrivateDevices = true;
      PrivateTmp = true;
      PrivateUsers = true;
      ProtectClock = true;
      ProtectControlGroups = true;
      ProtectHome = true;
      ProtectHostname = true;
      ProtectKernelLogs = true;
      ProtectKernelModules = true;
      ProtectKernelTunables = true;
      ProtectProc = "invisible";
      ProtectSystem = "strict";
      RemoveIPC = true;
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
        "AF_UNIX"
      ];
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      SystemCallArchitectures = "native";
      SystemCallFilter = [
        "@system-service"
        "~@privileged"
      ];
    };
  };

  services.vector.promScrapes.vmauth = {
    endpoint = "http://127.0.0.1:${toString config.ports.vmauth-internal}/metrics";
    sinks = [
      "victoriametrics"
      "grafana_cloud"
    ];
    after = [ "vmauth.service" ];
  };
}
