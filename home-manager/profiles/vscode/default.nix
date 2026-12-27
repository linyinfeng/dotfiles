{
  config,
  pkgs,
  lib,
  ...
}:
let
  wrapperArgs =
    # TODO remove --password-store=gnome-libsecret
    # wait for https://github.com/microsoft/vscode/issues/187338
    lib.optionals pkgs.stdenv.hostPlatform.isLinux [
      "--add-flags"
      "--password-store=gnome-libsecret"
    ]
    # The Antigravity VS Code extension spawns ~/.gemini/bin/agy directly instead
    # of the Nix agy wrapper. Append nodejs to PATH so /browser can launch
    # chrome-devtools-mcp via npx on NixOS without shadowing project devshell
    # Node.js or adding nodejs to the global user PATH.
    ++ lib.optionals config.world.profiles.llm.antigravity.enable [
      "--suffix"
      "PATH"
      ":"
      (lib.makeBinPath [ pkgs.nodejs ])
    ];

  vscodePackage =
    if wrapperArgs == [ ] then
      pkgs.vscode
    else
      pkgs.symlinkJoin {
        inherit (pkgs.vscode) pname version meta;
        paths = [ pkgs.vscode ];
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postBuild = ''
          target=$(readlink -f "$out/bin/code")
          rm "$out/bin/code"
          makeWrapper "$target" "$out/bin/code" \
            ${lib.escapeShellArgs wrapperArgs}
        '';
      };
in
{
  programs.vscode = {
    enable = true;
    package = vscodePackage;
    profiles.default = {
      extensions = with pkgs.vscode-extensions; [ ];
    };
  };

  programs.desktop-files.favorites = lib.mkOrder 1100 [ "code" ];

  programs.git.ignores = [
    "/.vscode"
  ];

  home.global-persistence.directories = [
    ".vscode"
    ".vscode-shared"

    ".config/Code"
  ];
}
