{
  config,
  pkgs,
  lib,
  ...
}:
{
  services.pipewire = {
    enable = true;
    wireplumber.enable = true;

    audio.enable = lib.mkDefault true;

    # emulations
    pulse.enable = lib.mkDefault true;
    alsa.enable = lib.mkDefault true;
  };
  services.pulseaudio.enable = lib.mkDefault false;

  # Prevent system users such as greetd's `greeter` (HOME=/var/empty) from
  # starting a stateless PipeWire/WirePlumber instance (e.g. socket-activated by
  # system76-scheduler) while holding seat0 ACLs on `/dev/snd/controlC*`, which
  # resets hardware ALSA capture mixers to WirePlumber's default 100% (+60 dB).
  # TODO: Remove once upstream PipeWire/WirePlumber user units use
  # `ConditionUser=!@system` instead of `ConditionUser=!root`.
  systemd.user = {
    sockets = {
      pipewire.unitConfig.ConditionUser = "!@system";
      pipewire-pulse = lib.mkIf config.services.pipewire.pulse.enable {
        unitConfig.ConditionUser = "!@system";
      };
    };
    services = {
      pipewire.unitConfig.ConditionUser = "!@system";
      pipewire-pulse = lib.mkIf config.services.pipewire.pulse.enable {
        unitConfig.ConditionUser = "!@system";
      };
      wireplumber = lib.mkIf config.services.pipewire.wireplumber.enable {
        unitConfig.ConditionUser = "!@system";
      };
    };
  };

  environment.systemPackages = with pkgs; [
    crosspipe
    # jack emulation is impure since nixpkgs dropped the global LD_LIBRARY_PATH;
    # jack clients start through `pw-jack <app>`
    pipewire.jack
    # easyeffects # TODO broken in aarch64-linux
  ];
  environment.global-persistence.user.directories = [
    ".local/state/wireplumber"
    ".config/easyeffects"
    ".local/share/easyeffects"
  ];
}
