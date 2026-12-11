{ ... }:
{
  programs.zellij = {
    enable = true;
    settings = {
      show_startup_tips = false;
      theme_dark = "solarized-dark";
      theme_light = "solarized-light";
      mouse_mode = true;
      keybinds._props.preset = "unlock-first";
    };
  };
}
