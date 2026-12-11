{ ... }:
{
  programs.zellij = {
    enable = true;
    settings = {
      show_startup_tips = false;
      theme_dark = "iceberg-dark";
      theme_light = "iceberg-light";
      mouse_mode = true;
      keybinds._props.preset = "unlock-first";
    };
  };
}
