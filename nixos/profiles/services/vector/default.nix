{ config, lib, ... }:
let
  inherit (config.lib.self.data)
    grafana_cloud_prom_remote_write_endpoint
    grafana_cloud_prom_username
    ;

  scrapes = config.services.vector.promScrapes;
  scrapeList = lib.mapAttrsToList (name: cfg: cfg // { inherit name; }) scrapes;
  inputsFor =
    sink: map (s: "${s.name}_remap") (lib.filter (s: builtins.elem sink s.sinks) scrapeList);

  vmInputs = inputsFor "victoriametrics";
  gcInputs = inputsFor "grafana_cloud";
  enableMetrics = vmInputs != [ ];
  enableGrafanaCloud = gcInputs != [ ];

  scrapeAfter = lib.unique (lib.concatMap (s: s.after) scrapeList);
  scrapeCredentials = lib.unique (lib.concatMap (s: s.credentials) scrapeList);

  mkScrapeSettings = s: {
    sources."${s.name}_metrics" = {
      type = "prometheus_scrape";
      inherit (s) endpoints;
      scrape_interval_secs = 60;
      scrape_timeout_secs = 15;
      endpoint_tag = "endpoint";
    }
    // s.extraSource;

    transforms."${s.name}_remap" = {
      type = "remap";
      inputs = [ "${s.name}_metrics" ];
      source =
        lib.concatStringsSep "\n" (
          lib.filter (x: x != "") [
            (lib.removeSuffix "\n" s.extraRemap)
            ".tags.instance = \"${config.networking.hostName}\""
            ".tags.job = \"${s.job}\""
            "del(.tags.endpoint)"
          ]
        )
        + "\n";
    };
  };
in
{
  options.services.vector.promScrapes = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, config, ... }:
        {
          options = {
            endpoint = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "Single Prometheus metrics endpoint URL to scrape.";
            };
            endpoints = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = lib.optional (config.endpoint != null) config.endpoint;
              description = "Prometheus metrics endpoint URLs to scrape.";
            };
            job = lib.mkOption {
              type = lib.types.str;
              default = name;
              description = "Prometheus job label attached to scraped metrics.";
            };
            sinks = lib.mkOption {
              type = lib.types.listOf (
                lib.types.enum [
                  "victoriametrics"
                  "grafana_cloud"
                ]
              );
              default = [ "victoriametrics" ];
              description = "Vector sinks that receive metrics from this scrape.";
            };
            after = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
              description = "Systemd units added to vector.service's After list.";
            };
            credentials = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
              description = "sops.secrets names exposed to vector.service via LoadCredential.";
            };
            extraSource = lib.mkOption {
              type = lib.types.attrsOf lib.types.anything;
              default = { };
              description = "Extra attributes merged into the Vector prometheus_scrape source.";
            };
            extraRemap = lib.mkOption {
              type = lib.types.lines;
              default = "";
              description = "Extra VRL statements run before standard instance/job tagging.";
            };
          };
        }
      )
    );
    default = { };
    description = "Declarative Prometheus scrape jobs collected by Vector.";
  };

  config = {
    assertions = map (s: {
      assertion = s.endpoints != [ ];
      message = "services.vector.promScrapes.${s.name} must define `endpoint` or a non-empty `endpoints` list.";
    }) scrapeList;

    services.vector = {
      enable = true;
      journaldAccess = true;
      validateConfig = true;
      settings = lib.mkMerge (
        [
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

            transforms.journald_remap = {
              type = "remap";
              inputs = [ "journald" ];
              source = ''
                if is_string(.message) {
                  .message = strip_ansi_escape_codes!(.message)
                }

                prio = to_string(.PRIORITY) ?? ""
                if prio == "0" || prio == "1" || prio == "2" {
                  .level = "critical"
                } else if prio == "3" {
                  .level = "error"
                } else if prio == "4" {
                  .level = "warning"
                } else if prio == "5" || prio == "6" {
                  .level = "info"
                } else if prio == "7" {
                  .level = "debug"
                }

                del(.__CURSOR)
                del(.__MONOTONIC_TIMESTAMP)
                del(.__REALTIME_TIMESTAMP)
                del(.__SEQNUM)
                del(.__SEQNUM_ID)
                del(._MACHINE_ID)
                del(._STREAM_ID)
                del(._CAP_EFFECTIVE)
                del(._RUNTIME_SCOPE)
                del(._SOURCE_REALTIME_TIMESTAMP)
                del(._SYSTEMD_CGROUP)
                del(.source_type)
              '';
            };

            sinks.victorialogs = {
              type = "http";
              inputs = [ "journald_remap" ];
              uri = "https://victorialogs.ts.li7g.com/insert/jsonline";
              compression = "gzip";
              encoding.codec = "json";
              framing.method = "newline_delimited";
              batch = {
                max_bytes = 2097152;
                timeout_secs = 60;
              };
              healthcheck.enabled = false;
              request.headers = {
                VL-Stream-Fields = "host,_SYSTEMD_UNIT,_SYSTEMD_USER_UNIT,_TRANSPORT";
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
              inputs = vmInputs;
              endpoint = "https://victoriametrics.ts.li7g.com/api/v1/write";
              batch = {
                max_bytes = 2097152;
                max_events = 10000;
                timeout_secs = 60;
              };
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
              inputs = gcInputs;
              endpoint = grafana_cloud_prom_remote_write_endpoint;
              healthcheck.enabled = false;
              auth = {
                strategy = "basic";
                user = toString grafana_cloud_prom_username;
                password = "SECRET[credentials.grafana_cloud_prom_token]";
              };
            };
          })
        ]
        ++ map mkScrapeSettings scrapeList
      );
    };

    systemd.services.vector = {
      after = scrapeAfter;
      serviceConfig.LoadCredential = [
        "victorialogs_write_token:${config.sops.secrets."victorialogs_write_token".path}"
      ]
      ++ lib.optional enableMetrics "victoriametrics_write_token:${
        config.sops.secrets."victoriametrics_write_token".path
      }"
      ++ lib.optional enableGrafanaCloud "grafana_cloud_prom_token:${
        config.sops.secrets."grafana_cloud_prom_token".path
      }"
      ++ map (secret: "${secret}:${config.sops.secrets.${secret}.path}") scrapeCredentials;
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
      (lib.genAttrs scrapeCredentials (_: {
        restartUnits = [ "vector.service" ];
      }))
    ];
  };
}
