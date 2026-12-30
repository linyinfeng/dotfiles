{
  lib,
  pkgs,
  ...
}:
let
  # Qoder CLI CN installs and updates itself under ~/.qoder-cn/bin/qoderclicn,
  # so nix only owns the entry points. Follow version.txt inside ~/.qoder-cn
  # rather than ~/.local/bin, which persistence does not keep.
  qoderclicn = pkgs.writeShellApplication {
    name = "qoderclicn";
    runtimeInputs = with pkgs; [ coreutils ];
    text = ''
      bin_dir="$HOME/.qoder-cn/bin/qoderclicn"
      version_file="$bin_dir/version.txt"
      if [ -r "$version_file" ]; then
        version=$(tr -d '[:space:]' < "$version_file")
        binary="$bin_dir/qoderclicn-$version"
        if [ -n "$version" ] && [ -x "$binary" ]; then
          exec "$binary" "$@"
        fi
      fi
      if [ -x "$HOME/.local/bin/qoderclicn" ]; then
        exec "$HOME/.local/bin/qoderclicn" "$@"
      fi
      printf 'qoderclicn is not installed; run qoderclicn-install\n' >&2
      exit 127
    '';
  };

  # Delegate to the upstream dispatcher when installed so `qodercn` matches
  # upstream behavior, with our qoderclicn wrapper guaranteed on PATH.
  qodercn = pkgs.writeShellApplication {
    name = "qodercn";
    runtimeInputs = [
      pkgs.bash
      qoderclicn
    ];
    text = ''
      entry="$HOME/.qoder-cn/entry/qodercn"
      if [ -x "$entry" ]; then
        exec bash "$entry" "$@"
      fi
      exec qoderclicn "$@"
    '';
  };

  # Bootstrap or reinstall through the upstream installer. --skip-path keeps it
  # from modifying shell profiles.
  qoderclicn-install = pkgs.writeShellApplication {
    name = "qoderclicn-install";
    runtimeInputs = with pkgs; [
      bash
      coreutils
      curl
      gnugrep
      gnused
      gnutar
      gzip
    ];
    text = ''
      installer=$(mktemp)
      trap 'rm -f "$installer"' EXIT
      curl -fsSL https://static.qoder.com.cn/qoder-cli-cn/install.sh -o "$installer"
      bash "$installer" --skip-path "$@"
    '';
  };
in
lib.mkIf (lib.meta.availableOn pkgs.stdenv.hostPlatform pkgs.llm-agents.qoder-cli-cn) {
  # Keep the executable user-writable for Qoder CLI CN's built-in updater.
  home.packages = [
    qoderclicn
    qodercn
    qoderclicn-install
  ];

  home.file = {
    ".qoder-cn/AGENTS.md".source = ../_context.md;
  };

  home.merge.".qoder-cn/settings.json".value = {
    skills.loadFromAgentsDirectory = true;
  };

  home.global-persistence.directories = [
    ".qoder-cn"
  ];

  programs.git.ignores = [
    ".qoder"
    ".qoder-cn"
  ];
}
