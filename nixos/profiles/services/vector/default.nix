{ config, lib, ... }:
let
  inherit (config.lib.self.data)
    grafana_cloud_prom_remote_write_endpoint
    grafana_cloud_prom_username
    ;
  vmauthEnabled = config.world.profiles.services.vmauth.enable;
  selfMonitoringInputs =
    lib.optional config.services.victoriametrics.enable "victoriametrics_remap"
    ++ lib.optional config.services.victorialogs.enable "victorialogs_remap"
    ++ lib.optional vmauthEnabled "vmauth_remap";
  enableMetrics =
    config.world.profiles.services.vector-system.enable
    || config.world.profiles.services.vector-http.enable
    || config.services.garage.enable
    || selfMonitoringInputs != [ ];
  enableGrafanaCloud = selfMonitoringInputs != [ ];

  mkPromScrape =
    {
      name,
      endpoint,
      job ? name,
      extraSource ? { },
    }:
    {
      sources."${name}_metrics" = {
        type = "prometheus_scrape";
        endpoints = [ endpoint ];
        scrape_interval_secs = 60;
        scrape_timeout_secs = 15;
        endpoint_tag = "endpoint";
      }
      // extraSource;

      transforms."${name}_remap" = {
        type = "remap";
        inputs = [ "${name}_metrics" ];
        source = ''
          .tags.instance = "${config.networking.hostName}"
          .tags.job = "${job}"
          del(.tags.endpoint)
        '';
      };
    };
in
{
  services.vector = {
    enable = true;
    journaldAccess = true;
    validateConfig = true;
    settings = lib.mkMerge [
      {
        secret.credentials = {
          type = "directory";
          path = "/run/credentials/vector.service";
          remove_trailing_whitespace = true;
        };

        sources.journald = {
          type = "journald";
          current_boot_only = true;
        };

        sinks.victorialogs = {
          type = "http";
          inputs = [ "journald" ];
          uri = "https://victorialogs.ts.li7g.com/insert/jsonline";
          compression = "gzip";
          encoding.codec = "json";
          framing.method = "newline_delimited";
          healthcheck.enabled = false;
          request.headers = {
            VL-Stream-Fields = "host,_SYSTEMD_UNIT,_SYSTEMD_USER_UNIT";
            VL-Msg-Field = "message";
            VL-Time-Field = "timestamp";
          };
          auth = {
            strategy = "bearer";
            token = "SECRET[credentials.victorialogs_write_token]";
          };
        };
      }

      (lib.mkIf enableMetrics {
        sinks.victoriametrics = {
          type = "prometheus_remote_write";
          inputs = lib.optional config.services.garage.enable "garage_remap" ++ selfMonitoringInputs;
          endpoint = "https://victoriametrics.ts.li7g.com/api/v1/write";
          healthcheck.enabled = false;
          auth = {
            strategy = "bearer";
            token = "SECRET[credentials.victoriametrics_write_token]";
          };
        };
      })

      (lib.mkIf enableGrafanaCloud {
        sinks.grafana_cloud = {
          type = "prometheus_remote_write";
          inputs = selfMonitoringInputs;
          endpoint = grafana_cloud_prom_remote_write_endpoint;
          healthcheck.enabled = false;
          auth = {
            strategy = "basic";
            user = toString grafana_cloud_prom_username;
            password = "SECRET[credentials.grafana_cloud_prom_token]";
          };
        };
      })

      (lib.mkIf config.services.garage.enable (mkPromScrape {
        name = "garage";
        endpoint = "http://[::1]:${toString config.ports.garage-admin}/metrics";
        extraSource.auth = {
          strategy = "bearer";
          token = "SECRET[credentials.garage_metrics_token]";
        };
      }))

      (lib.mkIf config.services.victoriametrics.enable (mkPromScrape {
        name = "victoriametrics";
        endpoint = "http://127.0.0.1:${toString config.ports.victoriametrics}/metrics";
      }))

      (lib.mkIf config.services.victorialogs.enable (mkPromScrape {
        name = "victorialogs";
        endpoint = "http://127.0.0.1:${toString config.ports.victorialogs}/metrics";
      }))

      (lib.mkIf vmauthEnabled (mkPromScrape {
        name = "vmauth";
        endpoint = "http://127.0.0.1:${toString config.ports.vmauth-internal}/metrics";
      }))
    ];
  };

  systemd.services.vector = {
    after =
      lib.optional config.services.prometheus.exporters.node.enable "prometheus-node-exporter.service"
      ++ lib.optional config.services.prometheus.exporters.blackbox.enable "prometheus-blackbox-exporter.service"
      ++ lib.optional config.services.garage.enable "garage.service"
      ++ lib.optional config.services.victoriametrics.enable "victoriametrics.service"
      ++ lib.optional config.services.victorialogs.enable "victorialogs.service"
      ++ lib.optional vmauthEnabled "vmauth.service";
    serviceConfig.LoadCredential = [
      "victorialogs_write_token:${config.sops.secrets."victorialogs_write_token".path}"
    ]
    ++ lib.optional enableMetrics "victoriametrics_write_token:${
      config.sops.secrets."victoriametrics_write_token".path
    }"
    ++ lib.optional enableGrafanaCloud "grafana_cloud_prom_token:${
      config.sops.secrets."grafana_cloud_prom_token".path
    }"
    ++ lib.optional config.services.garage.enable "garage_metrics_token:${
      config.sops.secrets."garage_metrics_token".path
    }";
  };

  sops.secrets = lib.mkMerge [
    {
      victorialogs_write_token = {
        terraformOutput.enable = true;
        restartUnits = [ "vector.service" ];
      };
    }
    (lib.mkIf enableMetrics {
      victoriametrics_write_token = {
        terraformOutput.enable = true;
        restartUnits = [ "vector.service" ];
      };
    })
    (lib.mkIf enableGrafanaCloud {
      grafana_cloud_prom_token = {
        terraformOutput.enable = true;
        restartUnits = [ "vector.service" ];
      };
    })
    (lib.mkIf config.services.garage.enable {
      garage_metrics_token.restartUnits = [ "vector.service" ];
    })
  ];
}
