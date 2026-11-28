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

    services.vector.promScrapes.node_exporter = {
      job = "node";
      endpoint = "http://127.0.0.1:${toString config.ports.prometheus-node-exporter}/metrics";
      after = [ "prometheus-node-exporter.service" ];
    };
  };
}
