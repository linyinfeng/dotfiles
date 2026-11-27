{ config, lib, ... }:
let
  mountPointsRegex = "^(${
    lib.concatMapStringsSep "|" lib.escapeRegex config.services.vector-system.diskMountPoints
  })$";
in
{
  options.services.vector-system.diskMountPoints = lib.mkOption {
    type = with lib.types; listOf str;
    description = ''
      Mount points to collect filesystem metrics for. One entry per distinct
      filesystem is enough: subvolumes of the same btrfs pool report the same
      capacity, and every mount point costs active series in Grafana Cloud.
    '';
  };

  config = {
    assertions = [
      {
        assertion = config.services.vector-system.diskMountPoints != [ ];
        message = ''
          services.vector-system.diskMountPoints is not set on this host.
          List the mount points to collect filesystem metrics for, e.g.
          [ "/nix" "/boot" ]; one entry per distinct filesystem is enough.
        '';
      }
    ];

    services.prometheus.exporters.node = {
      enable = true;
      listenAddress = "127.0.0.1";
      port = config.ports.prometheus-node-exporter;
      enabledCollectors = [
        "cpu"
        "diskstats"
        "filesystem"
        "hwmon"
        "loadavg"
        "meminfo"
        "netdev"
        "stat"
        "systemd"
        "time"
        "vmstat"
      ];
      extraFlags = [
        "--collector.disable-defaults"
        "--collector.filesystem.mount-points-include=${mountPointsRegex}"
        "--collector.netdev.device-exclude=^lo$"
        "--collector.vmstat.fields=^pswp(in|out)$"
        "--no-collector.stat.softirq"
        "--web.disable-exporter-metrics"
      ];
    };

    services.vector.settings = {
      sources.node_exporter = {
        type = "prometheus_scrape";
        endpoints = [ "http://127.0.0.1:${toString config.ports.prometheus-node-exporter}/metrics" ];
        # Grafana Cloud bills max(active series, DPM); 60s = 1 sample/min/series
        scrape_interval_secs = 60;
        scrape_timeout_secs = 15;
        endpoint_tag = "endpoint";
      };

      transforms = {
        # Whitelist only selected system metrics to keep Grafana Cloud active series low
        # (dropping per-unit node_systemd_unit_state and non-idle CPU modes; per-process
        # metrics such as host_metrics.process are intentionally excluded so they can be
        # routed separately to VictoriaMetrics later).
        node_exporter_filter = {
          type = "filter";
          inputs = [ "node_exporter" ];
          condition = ''
            .name == "node_boot_time_seconds" ||
            .name == "node_load1" ||
            .name == "node_load5" ||
            .name == "node_load15" ||
            .name == "node_procs_running" ||
            .name == "node_procs_blocked" ||
            (.name == "node_cpu_seconds_total" && .tags.mode == "idle") ||
            (.name == "node_systemd_units" && (.tags.state == "failed" || .tags.state == "activating" || .tags.state == "deactivating")) ||
            .name == "node_memory_MemTotal_bytes" ||
            .name == "node_memory_MemFree_bytes" ||
            .name == "node_memory_Buffers_bytes" ||
            .name == "node_memory_Cached_bytes" ||
            .name == "node_memory_SwapCached_bytes" ||
            .name == "node_memory_SwapTotal_bytes" ||
            .name == "node_memory_SwapFree_bytes" ||
            .name == "node_memory_Zswap_bytes" ||
            .name == "node_memory_Zswapped_bytes" ||
            .name == "node_vmstat_pswpin" ||
            .name == "node_vmstat_pswpout" ||
            .name == "node_filesystem_size_bytes" ||
            .name == "node_filesystem_avail_bytes" ||
            .name == "node_disk_read_bytes_total" ||
            .name == "node_disk_written_bytes_total" ||
            .name == "node_disk_reads_completed_total" ||
            .name == "node_disk_writes_completed_total" ||
            .name == "node_disk_io_time_seconds_total" ||
            .name == "node_network_receive_bytes_total" ||
            .name == "node_network_transmit_bytes_total" ||
            .name == "node_hwmon_temp_celsius" ||
            .name == "node_hwmon_chip_names"
          '';
        };

        node_exporter_remap = {
          type = "remap";
          inputs = [ "node_exporter_filter" ];
          source = ''
            .tags.host = "${config.networking.hostName}"
            .tags.instance = "${config.networking.hostName}"
            .tags.job = "node"
            del(.tags.endpoint)
          '';
        };
      };

      sinks.prometheus_remote_write.inputs = [ "node_exporter_remap" ];
    };
  };
}
