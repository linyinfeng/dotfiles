{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.lib.self) data;
  inherit (config) ports;
  oidcPam = pkgs.linyinfeng.oidc-pam;
  brokerConfig = config.sops.templates."oidc-pam-broker.yaml".path;
  brokerYaml = lib.generators.toYAML { } {
    server = {
      socket_path = "/run/oidc-auth/broker.sock";
      require_peer_auth = true;
      log_level = "info";
      audit_log = "/var/log/oidc-auth/audit.log";
      read_timeout = "30s";
      write_timeout = "30s";
      metrics_addr = "127.0.0.1:${toString ports.oidc-pam-metrics}";
    };
    oidc.providers = [
      {
        name = "zitadel";
        issuer = data.zitadel_issuer;
        client_id = data.zitadel_agent_ssh_client_id;
        scopes = [
          "openid"
          "profile"
          "email"
        ];
        user_mapping = {
          username_claim = "linux_username";
          email_claim = "email";
          name_claim = "name";
          roles_claim = "agent_ssh_roles";
          allowed_roles = [ "agent" ];
        };
        priority = 1;
        enabled_for_login = true;
        verification_only = false;
        require_pkce = false;
        require_id_token = true;
        # Zitadel's RFC 8628 device flow does not echo nonce in ID tokens;
        # present-but-mismatched nonces are still rejected.
        allow_missing_nonce = true;
      }
    ];
    authentication = {
      token_lifetime = "5m";
      refresh_threshold = "1m";
      max_concurrent_sessions = 10;
      max_pending_auths_per_source = 3;
      pending_auth_lifetime = "5m";
      require_local_account = true;
      allow_privileged_accounts = [ ];
    };
    security = {
      token_encryption_key = config.sops.placeholder.oidc_pam_token_encryption_key;
      audit_enabled = true;
      secure_token_storage = true;
      require_pkce = true;
      verify_audience = true;
      # RFC 8628 device flow cannot request re-authentication (max_age), so
      # capping auth_time rejects valid logins once the phone's Zitadel SSO
      # session outlives max_token_age. ID token exp/signature/iss/aud are
      # still enforced by go-oidc.
      max_token_age = "0s";
      clock_skew_tolerance = "2m";
      rate_limiting = {
        max_requests_per_minute = 10;
        max_concurrent_auths = 3;
      };
    };
    audit = {
      enabled = true;
      format = "json";
      retention_period = "7_years";
      events = [
        "authentication_attempts"
        "authorization_decisions"
        "token_validation"
        "session_management"
      ];
      outputs = [
        {
          type = "file";
          path = "/var/log/oidc-auth/audit.log";
          rotation = "daily";
        }
      ];
    };
  };
in
{
  environment.systemPackages = [ oidcPam ];

  sops.secrets.oidc_pam_token_encryption_key = {
    terraformOutput.enable = true;
    restartUnits = [ "oidc-auth-broker.service" ];
  };

  sops.templates."oidc-pam-broker.yaml" = {
    content = brokerYaml;
    mode = "0400";
    owner = "root";
    group = "root";
    restartUnits = [ "oidc-auth-broker.service" ];
  };

  systemd.services.oidc-auth-broker = {
    description = "OIDC PAM authentication broker";
    wantedBy = [ "multi-user.target" ];
    after = [
      "network-online.target"
      "home-agent.mount"
    ]
    ++ lib.optional config.networking.fw-proxy.enable "fw-proxy.service";
    requires = [ "home-agent.mount" ];
    wants = [ "network-online.target" ];
    environment = {
      OIDC_AUTH_DEV = "false";
    }
    // lib.optionalAttrs config.networking.fw-proxy.enable config.networking.fw-proxy.environment;
    serviceConfig = {
      ExecStart = "${oidcPam}/bin/oidc-auth-broker --config ${brokerConfig}";
      User = "root";
      Group = "root";
      RuntimeDirectory = "oidc-auth";
      RuntimeDirectoryMode = "0750";
      StateDirectory = "oidc-pam";
      StateDirectoryMode = "0700";
      LogsDirectory = "oidc-auth";
      LogsDirectoryMode = "0750";
      LockPersonality = true;
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectControlGroups = true;
      ProtectHome = false;
      ProtectHostname = true;
      ProtectKernelLogs = true;
      ProtectKernelModules = true;
      ProtectKernelTunables = true;
      ProtectSystem = "strict";
      ReadWritePaths = [ "/home/agent" ];
      RestrictAddressFamilies = [
        "AF_UNIX"
        "AF_INET"
        "AF_INET6"
      ];
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      CapabilityBoundingSet = [
        "CAP_CHOWN"
        "CAP_DAC_OVERRIDE"
        "CAP_SETUID"
        "CAP_SETGID"
      ];
      MemoryHigh = "384M";
      MemoryMax = "512M";
      Restart = "on-failure";
      RestartSec = "5s";
    };
  };

  services.openssh.extraConfig = lib.mkAfter ''
    Match User agent
      PasswordAuthentication no
      KbdInteractiveAuthentication yes
    Match All
  '';

  security.pam.services.sshd.rules.auth = {
    oidc-pam-only-agent = {
      order = config.security.pam.services.sshd.rules.auth.unix.order - 11;
      # pam_succeed_if's pam_sm_setcred() returns PAM_IGNORE; map ignore=ignore
      # so pam_setcred() does not jump past pam_oidc.so/pam_unix.so, and only
      # skip pam_oidc.so on explicit non-agent / unknown-user verdicts.
      control = "[success=ignore auth_err=1 user_unknown=1 ignore=ignore default=die]";
      modulePath = "${pkgs.linux-pam}/lib/security/pam_succeed_if.so";
      args = [
        "quiet"
        "user"
        "="
        "agent"
      ];
    };
    oidc-pam = {
      order = config.security.pam.services.sshd.rules.auth.unix.order - 10;
      control = "[success=done default=die]";
      modulePath = "${oidcPam}/lib/security/pam_oidc.so";
      args = [
        "socket=/run/oidc-auth/broker.sock"
        "timeout=120"
      ];
    };
  };

  services.vector.promScrapes.oidc-pam = lib.mkIf config.world.profiles.services.vector.enable {
    endpoint = "http://127.0.0.1:${toString ports.oidc-pam-metrics}/metrics";
    after = [ "oidc-auth-broker.service" ];
  };
}
