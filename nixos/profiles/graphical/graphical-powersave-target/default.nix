{ ... }:
{
  systemd.targets.graphical-powersave = {
    requires = [ "graphical.target" ];
    after = [ "graphical.target" ];
    conflicts = [
      "cowrie.service"
      "prometheus-node-exporter.service"
      "vector.service"
      "tailscaled.service"
      "zerotierone.service"
      "container@syncthing-yinfeng.service"
    ];
    unitConfig = {
      AllowIsolate = true;
    };
  };
}
