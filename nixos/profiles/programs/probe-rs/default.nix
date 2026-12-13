{ pkgs, ... }:
let
  # TODO: remove when upstream probe-rs udev rules use uaccess
  # Strip legacy plugdev group from upstream 69-probe-rs.rules and rely on
  # systemd's dynamic uaccess ACLs (TAG+="uaccess", evaluated by 73-seat-late.rules).
  probeRsUdevRules =
    pkgs.runCommand "probe-rs-udev-rules"
      {
        src = "${pkgs.probe-rs-tools}/etc/udev/rules.d/69-probe-rs.rules";
      }
      ''
        install -Dm644 "$src" "$out/lib/udev/rules.d/69-probe-rs.rules"
        sed -i -E 's/MODE="0?660", GROUP="plugdev", //g' "$out/lib/udev/rules.d/69-probe-rs.rules"
        if grep -q 'plugdev' "$out/lib/udev/rules.d/69-probe-rs.rules"; then
          echo "Unexpected plugdev reference remaining in 69-probe-rs.rules" >&2
          exit 1
        fi
      '';
in
{
  environment.systemPackages = with pkgs; [ probe-rs-tools ];
  services.udev.packages = [ probeRsUdevRules ];
}
