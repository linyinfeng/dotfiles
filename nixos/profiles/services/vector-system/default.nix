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
      filesystem avoids duplicate capacity metrics across btrfs subvolumes.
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
      enabledCollectors = [ "systemd" ];
      extraFlags = [
        "--collector.filesystem.mount-points-include=${mountPointsRegex}"
        "--collector.netdev.device-exclude=^lo$"
      ];
    };

    services.vector.settings = {
      sources.node_exporter = {
        type = "prometheus_scrape";
        endpoints = [ "http://127.0.0.1:${toString config.ports.prometheus-node-exporter}/metrics" ];
        scrape_interval_secs = 60;
        scrape_timeout_secs = 15;
        endpoint_tag = "endpoint";
      };

      transforms.node_exporter_remap = {
        type = "remap";
        inputs = [ "node_exporter" ];
        source = ''
          .tags.instance = "${config.networking.hostName}"
          .tags.job = "node"
          del(.tags.endpoint)
        '';
      };

      sinks.victoriametrics.inputs = [ "node_exporter_remap" ];
    };
  };
}
