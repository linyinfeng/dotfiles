{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.hermes;
  hermesPackages = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
  hermesAgent = hermesPackages.hermes-agent.withPythonPackages (_: [ ]);
  hermesHome = "${config.home.homeDirectory}/.hermes";
  dashboardEnabled = cfg.dashboard.port != null;
  telegramEnabled = cfg.telegram.envFile != null;
  yaml = pkgs.formats.yaml { };
  modelKey = config.home.env.secretPaths.litellmApiKey or null;
  seedConfig = yaml.generate "hermes-config.yaml" {
    model = {
      provider = "custom";
      default = "hermes";
      base_url = "https://llm.li7g.com/v1";
      api_key = "${"$"}{HERMES_TEAM_LITELLM_API_KEY}";
    };
  };
  prepareScript = pkgs.writers.writePython3 "hermes-prepare" { doCheck = false; } ''
    import os
    import re
    from pathlib import Path
    from tempfile import NamedTemporaryFile

    MODEL_KEY = "HERMES_TEAM_LITELLM_API_KEY"
    root = Path(os.environ["HERMES_HOME"])
    root.mkdir(mode=0o700, parents=True, exist_ok=True)

    config_path = root / "config.yaml"
    if not config_path.exists():
        content = Path("${seedConfig}").read_bytes()
        with NamedTemporaryFile(dir=root, delete=False) as f:
            pending = Path(f.name)
            try:
                f.write(content)
                f.close()
                try:
                    config_path.hardlink_to(pending)
                except FileExistsError:
                    pass
            finally:
                pending.unlink(missing_ok=True)

    key_file = os.environ.get("HERMES_MODEL_KEY_FILE")
    if key_file:
        key = Path(key_file).read_text().strip()
        if not re.fullmatch(r"[A-Za-z0-9._~+/-]+=*", key):
            raise ValueError("Invalid LiteLLM key format")
        env_path = root / ".env"
        original = env_path.read_text() if env_path.exists() else ""
        remainder = re.sub(
            rf"^[ \t]*(?:export[ \t]+)?{MODEL_KEY}[ \t]*=[^\n]*(?:\n|$)",
            "",
            original,
            flags=re.MULTILINE,
        )
        updated = remainder if not remainder or remainder.endswith("\n") else remainder + "\n"
        updated += f"{MODEL_KEY}={key}\n"
        if original != updated:
            with NamedTemporaryFile(dir=root, delete=False) as f:
                pending = Path(f.name)
                try:
                    f.write(updated.encode())
                    f.close()
                    pending.replace(env_path)
                finally:
                    pending.unlink(missing_ok=True)
  '';
in
{
  options.programs.hermes = {
    package = lib.mkPackageOption { hermes-agent = hermesAgent; } "hermes-agent" { };
    dashboard.port = lib.mkOption {
      type = lib.types.nullOr lib.types.port;
      default = null;
      description = "Loopback port for the Hermes dashboard. Set only behind an authenticated reverse proxy.";
    };
    telegram = {
      envFile = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Runtime environment file containing TELEGRAM_BOT_TOKEN.";
      };
      userId = lib.mkOption {
        type = lib.types.nullOr lib.types.ints.positive;
        default = null;
        description = "Telegram account allowed to use the bot.";
      };
    };
  };

  config = {
    home.packages = [ cfg.package ];
    home.global-persistence.directories = [ ".hermes" ];

    systemd.user.services = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
      hermes-gateway = {
        Unit.Description = "Hermes gateway";
        Service = {
          ExecStartPre = [ "${prepareScript}" ];
          ExecStart = "${lib.getExe cfg.package} -p default gateway run";
          EnvironmentFile = lib.mkIf telegramEnabled cfg.telegram.envFile;
          ExecStop = "-${pkgs.procps}/bin/kill -INT $MAINPID";
          Restart = "on-failure";
          RestartSec = "10s";
          Environment = [
            "HERMES_HOME=${hermesHome}"
            "HERMES_BIN=${lib.getExe cfg.package}"
            "PATH=${
              lib.makeBinPath [
                pkgs.git
                pkgs.gh
              ]
            }:${config.home.profileDirectory}/bin:/run/current-system/sw/bin"
          ]
          ++ lib.optionals (modelKey != null) [ "HERMES_MODEL_KEY_FILE=${modelKey}" ]
          ++ lib.optionals config.home.env.proxy.enable config.home.env.proxy.stringEnvironment
          ++ lib.optionals (telegramEnabled && cfg.telegram.userId != null) [
            "TELEGRAM_ALLOWED_USERS=${toString cfg.telegram.userId}"
          ];
          UMask = "0077";
        };
        Install.WantedBy = [ "default.target" ];
      };
      hermes-dashboard = lib.mkIf dashboardEnabled {
        Unit = {
          Description = "Hermes web dashboard";
          After = [ "hermes-gateway.service" ];
        };
        Service = {
          ExecStart = "${lib.getExe cfg.package} -p default dashboard --host 127.0.0.1 --port ${toString cfg.dashboard.port} --no-open --skip-build";
          Environment = [ "HERMES_HOME=${hermesHome}" ];
          Restart = "on-failure";
          RestartSec = "10s";
          UMask = "0077";
        };
        Install.WantedBy = [ "default.target" ];
      };
    };
  };
}
