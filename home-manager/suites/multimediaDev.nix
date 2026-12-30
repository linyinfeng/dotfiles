{ ... }:
{
  world = {
    profiles = {
      alacritty.enable = true;
      kitty.enable = true;
      llm.orca.enable = true;
      vscode.enable = true;
      wezterm.enable = true;
      xdg-dirs.enable = true;
    };
    suites = {
      development.enable = true;
      multimedia.enable = true;
    };
  };
}
