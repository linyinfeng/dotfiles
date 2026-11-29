{
  config,
  lib,
  ...
}:
{
  imports = [ ./_hardware.nix ];

  config = lib.mkMerge [
    {
      world = {
        profiles.services = {
          garage.enable = true;
          victorialogs.enable = true;
          victoriametrics.enable = true;
        };
        suites.overseaServer.enable = true;
      };

      environment.global-persistence = {
        enable = true;
        root = "/persist";
      };

      # Garage LMDB metadata lives on the SSD @garage-meta subvolume with nodatacow.
      # Mounted as a sibling StateDirectory because DynamicUser=true cannot idmap nested mounts.
      services.garage.settings.metadata_dir = lib.mkForce "/var/lib/garage-meta";
      systemd.tmpfiles.rules = [
        "h /var/lib/private/garage-meta - - - - +C"
      ];
      systemd.services.garage = {
        unitConfig.RequiresMountsFor = [
          "/var/lib/private/garage-meta"
        ];
        serviceConfig.StateDirectory = lib.mkForce [
          "garage"
          "garage-meta"
        ];
      };
    }

    (lib.mkIf (!config.system.is-vm) {
      environment.etc."systemd/network/45-ens18.network".source = config.sops.templates."ens18".path;

      sops.secrets = {
        toucan_network_address_v4 = {
          predefined.enable = true;
          reloadUnits = [ "systemd-networkd.service" ];
        };
        toucan_network_gateway_v4 = {
          predefined.enable = true;
          reloadUnits = [ "systemd-networkd.service" ];
        };
        toucan_network_subnet_v4 = {
          predefined.enable = true;
          reloadUnits = [ "systemd-networkd.service" ];
        };
      };

      sops.templates."ens18" = {
        content = ''
          [Match]
          Name=ens18

          [Network]
          Address=${config.sops.placeholder."toucan_network_address_v4"}/${
            config.sops.placeholder."toucan_network_subnet_v4"
          }
          Gateway=${config.sops.placeholder."toucan_network_gateway_v4"}
          DNS=8.8.8.8 1.1.1.1
          IPv6AcceptRA=no
        '';
        owner = "systemd-network";
      };
    })

    {
      topology.self.interfaces.ens18 = {
        network = "internet";
        renderer.hidePhysicalConnections = config.topology.tidy;
        physicalConnections = [
          (config.lib.topology.mkConnection "internet" "*")
        ];
      };
    }

    { system.stateVersion = "26.05"; }
  ];
}
