{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.lib.self) data;
  vmEnabled = config.services.victoriametrics.enable;
  vlEnabled = config.services.victorialogs.enable;
  oidcReadEnabled =
    (vmEnabled || vlEnabled)
    && (data ? zitadel_issuer)
    && (data ? zitadel_observability_project_id)
    && (data ? zitadel_yinfeng_user_id);
  vmUpstream = "http://127.0.0.1:${toString config.ports.victoriametrics}";
  vlUpstream = "http://127.0.0.1:${toString config.ports.victorialogs}";
  escapeRegex = lib.escape (lib.stringToCharacters "\\.+*?()|[]{}^$");
  indent =
    spaces: text:
    lib.concatMapStringsSep "\n" (line: spaces + line) (
      lib.filter (line: line != "") (lib.splitString "\n" text)
    );

  vmReadQueryPaths = ''
    - '/health'
    - '/api/v1/(query|query_range|query_exemplars|series|labels|metadata|rules|alerts|format_query|parse_query)'
    - '/api/v1/label/[^/]+/values'
    - '/api/v1/status/(buildinfo|tsdb|active_queries|top_queries)'
    - '/prometheus/api/v1/(query|query_range|query_exemplars|series|labels|metadata|rules|alerts|format_query|parse_query)'
    - '/prometheus/api/v1/label/[^/]+/values'
    - '/prometheus/api/v1/status/(buildinfo|tsdb|active_queries|top_queries)'
  '';

  vlReadPaths = ''
    - '/health'
    - '/select/logsql/.*'
  '';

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
    ${indent "        " vmReadQueryPaths}
            - '/api/v1/export(/.*)?'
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
    ${indent "        " vlReadPaths}
          url_prefix: '${vlUpstream}'
  '';

  oidcUrlMaps = lib.concatStrings (
    lib.optional vmEnabled ''
      - src_hosts:
          - 'victoriametrics\..*'
        src_paths:
      ${indent "    " vmReadQueryPaths}
        url_prefix: '${vmUpstream}'
    ''
    ++ lib.optional vlEnabled ''
      - src_hosts:
          - 'victorialogs\..*'
        src_paths:
      ${indent "    " vlReadPaths}
        url_prefix: '${vlUpstream}'
    ''
  );

  oidcUsers = ''
    - name: observability-oidc-read
      jwt:
        oidc:
          issuer: "${data.zitadel_issuer}"
        match_claims:
          iss: '${escapeRegex data.zitadel_issuer}'
          aud: '${escapeRegex data.zitadel_observability_project_id}'
          sub: '${escapeRegex data.zitadel_yinfeng_user_id}'
        default_vm_access_claim: {}
      url_map:
    ${indent "    " oidcUrlMaps}
  '';

  authUsersYaml = lib.concatStrings (
    lib.optional vmEnabled vmUsers
    ++ lib.optional vlEnabled vlUsers
    ++ lib.optional oidcReadEnabled oidcUsers
  );
in
{
  sops.templates."vmauth-auth.yml".content = ''
    users:
    ${indent "  " authUsersYaml}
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
    ++ lib.optional oidcReadEnabled "network-online.target"
    ++ lib.optional vmEnabled "victoriametrics.service"
    ++ lib.optional vlEnabled "victorialogs.service";
    wants = lib.optional oidcReadEnabled "network-online.target";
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
