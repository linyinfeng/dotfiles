{ config, lib, ... }:
let
  inherit (config.lib.self.data)
    loki_username
    loki_host
    influxdb_url
    influxdb_username
    ;
  enableRemoteWrite =
    config.world.profiles.services.vector-system.enable
    || config.world.profiles.services.vector-http.enable
    || config.services.garage.enable;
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

        transforms = {
          # Match Alloy's 6h max_age so replaying a long-running boot on first start
          # does not push stale entries rejected by Loki.
          journald_age_filter = {
            type = "filter";
            inputs = [ "journald" ];
            condition = ''
              ts, err = timestamp(.timestamp)
              err != null || to_unix_timestamp(now()) - to_unix_timestamp(ts) <= 21600
            '';
          };

          journald_remap = {
            type = "remap";
            inputs = [ "journald_age_filter" ];
            source = ''
              labels = {
                "host": "${config.networking.hostName}",
                "job": "systemd-journal",
              }
              if exists(.PRIORITY) {
                p = string!(.PRIORITY)
                labels.priority = p
                lvl, err = to_syslog_level(to_int(p) ?? 6)
                if err == null {
                  labels.level = lvl
                }
              }
              if exists(._SYSTEMD_UNIT) { labels.unit = string!(._SYSTEMD_UNIT) }
              if exists(._SYSTEMD_USER_UNIT) { labels.user_unit = string!(._SYSTEMD_USER_UNIT) }
              if exists(._BOOT_ID) { labels.boot_id = string!(._BOOT_ID) }
              if exists(._COMM) { labels.command = string!(._COMM) }
              .loki_labels = labels
            '';
          };
        };

        sinks.loki = {
          type = "loki";
          inputs = [ "journald_remap" ];
          endpoint = "https://${loki_host}";
          out_of_order_action = "accept";
          encoding.codec = "text";
          healthcheck.enabled = false;
          auth = {
            strategy = "basic";
            user = toString loki_username;
            password = "SECRET[credentials.loki_password]";
          };
          labels."*" = "{{ loki_labels }}";
        };
      }

      (lib.mkIf enableRemoteWrite {
        sinks.prometheus_remote_write = {
          type = "prometheus_remote_write";
          inputs = lib.optional config.services.garage.enable "garage_remap";
          endpoint = "${influxdb_url}/api/prom/push";
          healthcheck.enabled = false;
          auth = {
            strategy = "basic";
            user = toString influxdb_username;
            password = "SECRET[credentials.influxdb_token]";
          };
        };
      })

      (lib.mkIf config.services.garage.enable {
        sources.garage = {
          type = "prometheus_scrape";
          endpoints = [ "http://[::1]:${toString config.ports.garage-admin}/metrics" ];
          scrape_interval_secs = 60;
          scrape_timeout_secs = 15;
          endpoint_tag = "endpoint";
          auth = {
            strategy = "bearer";
            token = "SECRET[credentials.garage_metrics_token]";
          };
        };

        transforms.garage_remap = {
          type = "remap";
          inputs = [ "garage" ];
          source = ''
            .tags.instance = "${config.networking.hostName}"
            .tags.job = "garage"
            del(.tags.endpoint)
          '';
        };
      })
    ];
  };

  systemd.services.vector = {
    after =
      lib.optional config.services.prometheus.exporters.node.enable "prometheus-node-exporter.service"
      ++ lib.optional config.services.prometheus.exporters.blackbox.enable "prometheus-blackbox-exporter.service"
      ++ lib.optional config.services.garage.enable "garage.service";
    serviceConfig.LoadCredential = [
      "loki_password:${config.sops.secrets."loki_password".path}"
    ]
    ++ lib.optional enableRemoteWrite "influxdb_token:${config.sops.secrets."influxdb_token".path}"
    ++ lib.optional config.services.garage.enable "garage_metrics_token:${
      config.sops.secrets."garage_metrics_token".path
    }";
  };

  sops.secrets = lib.mkMerge [
    {
      loki_password = {
        terraformOutput.enable = true;
        restartUnits = [ "vector.service" ];
      };
    }
    (lib.mkIf enableRemoteWrite {
      influxdb_token = {
        terraformOutput.enable = true;
        restartUnits = [ "vector.service" ];
      };
    })
    (lib.mkIf config.services.garage.enable {
      garage_metrics_token.restartUnits = [ "vector.service" ];
    })
  ];
}
