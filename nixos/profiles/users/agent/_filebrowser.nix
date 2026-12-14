{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.lib) personalOidc;
  inherit (config) ports;
  configFile = (pkgs.formats.yaml { }).generate "filebrowser-agent.yaml" {
    http = {
      port = ports.filebrowser-agent;
      listen = "127.0.0.1";
    };
    server = {
      cacheDir = "/var/cache/filebrowser-agent";
      database.path = "/var/lib/filebrowser-agent/filebrowser.sqlite";
      sources = [
        {
          path = "/home/agent/Projects";
          name = "agent";
          config.defaultEnabled = true;
        }
      ];
    };
    auth.methods.noauth = true;
  };
in
{
  systemd.services.filebrowser-agent = {
    description = "FileBrowser Quantum for agent";
    after = [ "network.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      User = "agent";
      Group = "agent";
      WorkingDirectory = "/home/agent";
      StateDirectory = "filebrowser-agent";
      CacheDirectory = "filebrowser-agent";
      ExecStart = "${lib.getExe pkgs.filebrowser-quantum} -c ${configFile}";
      Restart = "on-failure";
      DevicePolicy = "closed";
      LockPersonality = true;
      MemoryDenyWriteExecute = true;
      NoNewPrivileges = true;
      PrivateDevices = true;
      ProtectControlGroups = true;
      ProtectKernelModules = true;
      ProtectKernelTunables = true;
      RestrictAddressFamilies = [
        "AF_UNIX"
        "AF_INET"
        "AF_INET6"
      ];
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      UMask = "0077";
    };
  };

  services.nginx = {
    appendHttpConfig = ''
      map "$host:$server_port" $agent_authority {
        default "";
        "agent.li7g.com:${toString ports.https-alternative}" "agent.li7g.com:${toString ports.https-alternative}";
        "agent.li7g.com:${toString ports.https}" "agent.li7g.com";
        "agent.ts.li7g.com:${toString ports.https}" "agent.ts.li7g.com";
      }
    '';
    virtualHosts."agent.*" = {
      forceSSL = true;
      inherit (config.security.acme.tfCerts."li7g_com".nginxSettings)
        sslCertificate
        sslCertificateKey
        ;
      extraConfig = ''
        if ($agent_authority = "") { return 421; }
      '';
      locations = personalOidc.nginxLocations "$agent_authority" // {
        "/" = {
          proxyPass = "http://127.0.0.1:${toString ports.filebrowser-agent}";
          extraConfig = ''
            ${personalOidc.authRequest}
            ${personalOidc.loginRedirect}
            client_max_body_size 0;
            proxy_buffering off;
          '';
        };
      };
    };
  };
}
