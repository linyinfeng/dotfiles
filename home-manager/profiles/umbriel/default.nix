{
  config,
  lib,
  pkgs,
  ...
}:
let
  # `spawn` hands the rest of the string to a shell, so each word keeps its
  # quoting.
  spawn = command: "spawn ${lib.escapeShellArgs command}";
  noctaliaMsg =
    args:
    spawn (
      [
        "noctalia"
        "msg"
      ]
      ++ args
    );

  # `noctalia msg session lock` returns before the compositor has presented the
  # lock scene, so blanking straight away can land on the desktop still being
  # visible; one second keeps the order deterministic.
  noctaliaLockScreen = pkgs.writeShellApplication {
    name = "noctalia-lock-screen";
    text = ''
      noctalia msg session lock
      sleep 1
      noctalia msg dpms-off
    '';
  };

  # Close the focused window; for Zellij terminal windows, delete single-client
  # random-named sessions whose panes are all idle, and detach otherwise.
  smartWindowClose = pkgs.writeShellApplication {
    name = "smart-window-close";
    runtimeInputs = with pkgs; [
      libnotify
      python3
    ];
    text = ''exec python3 "${./_smart-window-close.py}" "$@"'';
  };

  mirror = pkgs.writeShellApplication {
    name = "mirror";
    runtimeInputs = [ pkgs.wl-mirror ];
    text = ''
      wl-mirror --backend screencopy-dmabuf --fullscreen-output "$2" "$1"
    '';
  };

  # Wheel chords fire once per scroll event, so one flick would otherwise move
  # several columns or workspaces.
  wheelCooldownMs = 100;

  # Umbriel repeats press bindings by default; toggles and one-shots opt out.
  once = action: {
    inherit action;
    repeat = false;
  };

  repeating =
    key: action:
    lib.nameValuePair key (
      if lib.hasInfix "Wheel" key then
        {
          inherit action;
          cooldown_ms = wheelCooldownMs;
        }
      else
        action
    );

  # A direction's focus and move actions follow its term: columns are focused
  # and moved as a whole left and right, rows of a column up and down.
  directions = {
    left = {
      term = "column";
      keys = [
        "Left"
        "B"
        "WheelLeft"
      ];
    };
    down = {
      term = "window";
      keys = [
        "Down"
        "N"
      ];
    };
    up = {
      term = "window";
      keys = [
        "Up"
        "P"
      ];
    };
    right = {
      term = "column";
      keys = [
        "Right"
        "F"
        "WheelRight"
      ];
    };
  };

  directionBinds = lib.listToAttrs (
    lib.concatMap (
      direction:
      lib.concatMap (
        key:
        let
          term = directions.${direction}.term;
        in
        [
          (repeating "Mod+${key}" "window-focus-${direction}")
          (repeating "Mod+Shift+${key}" "${term}-move-${direction}")
          (repeating "Mod+Ctrl+${key}" "output-focus-${direction}")
          (repeating "Mod+Shift+Ctrl+${key}" "column-move-to-output-${direction}")
        ]
      ) directions.${direction}.keys
    ) (lib.attrNames directions)
  );

  # `previous`/`next` are the workspace switch, `up`/`down` the workspace's own
  # position in the list.
  workspaceDirections = {
    up = {
      word = "previous";
      keys = [
        "Page_Up"
        "W"
        "WheelUp"
      ];
    };
    down = {
      word = "next";
      keys = [
        "Page_Down"
        "S"
        "WheelDown"
      ];
    };
  };

  workspaceBinds = lib.listToAttrs (
    lib.concatMap (
      direction:
      lib.concatMap (
        key:
        let
          word = workspaceDirections.${direction}.word;
        in
        [
          (repeating "Mod+${key}" "workspace-${word}")
          (repeating "Mod+Shift+${key}" "column-move-to-workspace-${word}")
          (repeating "Mod+Ctrl+${key}" "workspace-move-${direction}")
        ]
      ) workspaceDirections.${direction}.keys
    ) (lib.attrNames workspaceDirections)
  );

  # Positional workspace slots on dynamic outputs require `--index`; bare
  # numbers select named workspaces.
  workspaceIndexBinds = lib.listToAttrs (
    lib.concatMap (index: [
      (lib.nameValuePair "Mod+${toString index}" (once "workspace-switch --index ${toString index}"))
      (lib.nameValuePair "Mod+Shift+${toString index}" (
        once "column-move-to-workspace --index ${toString index}"
      ))
    ]) (lib.range 1 9)
  );

  specialBinds = {
    # overview, switcher, scratchpad and help
    "Mod+O" = once "overview-toggle";
    "Mod+Shift+Slash" = once "cheatsheet-toggle";
    "Alt+Tab" = once (noctaliaMsg [
      "window-switcher"
      "hold"
    ]);
    # Kept off Super+Space: the compositor consumes its keybinds before the IME
    # sees them, and fcitx5 triggers on it.
    "Mod+grave" = "scratchpad-toggle";
    "Mod+Shift+grave" = once "window-toggle-scratchpad";
    "Mod+Tab" = "scratchpad-focus-next";

    # applications, session and system
    "Mod+Return" = once (spawn [
      "zellij"
      "terminal"
    ]);
    "Mod+Shift+Return" = once (spawn [
      "zellij"
      "terminal"
      "--sessions"
    ]);
    "Mod+Ctrl+Return" = once (spawn [
      "zellij"
      "terminal"
      "--inbox"
    ]);
    "Mod+X" = once (spawn [ "hexecute" ]);
    "Mod+D" = once (noctaliaMsg [
      "panel-toggle"
      "launcher"
    ]);
    "Mod+L" = once (spawn [ (lib.getExe noctaliaLockScreen) ]);
    "Mod+Ctrl+E" = once (noctaliaMsg [
      "panel-toggle"
      "session"
    ]);
    "Mod+Escape" = {
      action = "shortcuts-inhibit-toggle";
      repeat = false;
      allow_when_inhibited = true;
    };

    # volume and brightness
    "XF86AudioRaiseVolume" = {
      action = noctaliaMsg [ "volume-up" ];
      allow_when_locked = true;
    };
    "XF86AudioLowerVolume" = {
      action = noctaliaMsg [ "volume-down" ];
      allow_when_locked = true;
    };
    "XF86AudioMute" = {
      action = noctaliaMsg [ "volume-mute" ];
      repeat = false;
      allow_when_locked = true;
    };
    "XF86AudioMicMute" = {
      action = noctaliaMsg [ "mic-mute" ];
      repeat = false;
      allow_when_locked = true;
    };
    "XF86MonBrightnessUp" = {
      action = noctaliaMsg [ "brightness-up" ];
      allow_when_locked = true;
    };
    "XF86MonBrightnessDown" = {
      action = noctaliaMsg [ "brightness-down" ];
      allow_when_locked = true;
    };

    # windows
    "Mod+Q" = once (spawn [ (lib.getExe smartWindowClose) ]);
    "Mod+Shift+Q" = once "window-close";
    "Mod+MouseMiddle" = once (spawn [ (lib.getExe smartWindowClose) ]);
    "Mod+A" = once "column-focus-first";
    "Mod+E" = once "column-focus-last";
    "Mod+Shift+A" = once "column-move-to-first";
    "Mod+Shift+E" = once "column-move-to-last";
    "Mod+BracketLeft" = once "window-consume-or-expel-left";
    "Mod+BracketRight" = once "window-consume-or-expel-right";
    "Mod+T" = once "column-toggle-tabbed";
    "Mod+R" = once "window-cycle-primary-extent";
    # Umbriel has no reset for a row's extent; the full extent is the closest
    # idempotent equivalent.
    "Mod+Shift+R" = once "window-set-secondary-extent 1.0";
    "Mod+M" = once "window-toggle-maximize";
    "Mod+Shift+M" = once "window-toggle-fullscreen";
    "Mod+Ctrl+M" = once "window-toggle-maximize-to-edges";
    "Mod+C" = once "column-center";
    "Mod+Minus" = "window-modify-primary-extent -0.1";
    "Mod+Equal" = "window-modify-primary-extent 0.1";
    "Mod+Shift+Minus" = "window-modify-secondary-extent -0.1";
    "Mod+Shift+Equal" = "window-modify-secondary-extent 0.1";
    "Mod+BackSlash" = once "window-focus-switch-floating";
    "Mod+Shift+BackSlash" = once "window-toggle-floating";

    # screenshots (handed over to noctalia when it is running)
    "Print" = once "screenshot-region";
    "Ctrl+Print" = once "screenshot-output";
    "Ctrl+Shift+Print" = once "screenshot-output --no-save-to-file --copy-to-clipboard";
    "Alt+Print" = once "screenshot-window";
    "Alt+Shift+Print" = once "screenshot-window --no-save-to-file --copy-to-clipboard";
  };

  settings = {
    # Noctalia writes its theme into this included file.
    include.optional.files = [ "noctalia.toml" ];

    general = {
      # Keep focus on the current window for untrusted activation requests
      # (e.g. Zellij's visual bell) so they mark the window urgent instead of
      # stealing focus; trusted activations such as clicking a noctalia
      # notification still focus their target.
      focus_on_activate = false;
      # Show the cheatsheet only on demand.
      show_cheatsheet = false;
    };

    input = {
      keyboard = {
        layout = "us";
        repeat_delay = 600;
        repeat_rate = 25;
        track_layout = "global";
      };
      touchpad = {
        tap = true;
        natural_scroll = true;
        disable_while_typing = true;
      };
      # Reveal only windows that are already fully visible.
      focus = {
        follows_mouse = "sloppy";
        follows_mouse_max_scroll = 0.0;
      };
      # Move the pointer along with keyboard-driven focus.
      cursor = {
        theme = "Adwaita";
        size = 24;
        follows_focus = true;
      };
    };

    layout = {
      gap = 8;
      extent_presets = [
        0.333333
        0.5
        0.666667
        1.0
      ];
      struts = {
        left = 0;
        right = 0;
        top = 0;
        bottom = 0;
      };
      scrolling = {
        default_extent_fraction = 0.5;
        center_focused = "never";
      };
    };

    workspaces = {
      back_and_forth = true;
      empty_above = true;
    };

    # https://docs.noctalia.dev/noctalia/compositor-settings/umbriel/
    appearance = {
      prefer_no_csd = true;
      blur = {
        enabled = true;
        optimized = true;
        passes = 3;
        radius = 3;
      };
    };

    animation = {
      windows_in.style = "fade";
      windows_out.style = "fade";
    };

    # https://docs.noctalia.dev/noctalia/compositor-settings/umbriel/
    layer_rule = [
      {
        match.namespace = "^noctalia-(bar-[^\"]+|notification|dock|panel|attached-panel|osd)$";
        blur = true;
        blur_ignore_alpha = 0.5;
        blur_optimized = false;
      }
    ];

    window_rule = [
      {
        blur = true;
        blur_optimized = true;
      }
      # Noctalia's settings window and its screencast source picker.
      {
        match.app_id = "^dev.noctalia.Noctalia$";
        default_floating = true;
        default_floating_size_px = {
          width = 1020;
          height = 900;
        };
      }
      {
        match.app_id = "^dev.noctalia.UmbrielSharePicker$";
        default_floating = true;
        default_floating_size_px = {
          width = 800;
          height = 600;
        };
      }
      # Pin noctalia's notification toasts to the bottom right.
      {
        match.title = "^notificationtoasts_.+_desktop";
        default_position = {
          x = 0;
          y = 0;
          anchor = "bottom_right";
        };
        default_focused = false;
        default_pinned = true;
      }
      {
        match.title = "^(Picture-in-Picture|Picture in picture)$";
        default_floating = true;
        default_maximize = false;
        default_position = {
          x = 20;
          y = 20;
          anchor = "bottom_right";
        };
      }
      {
        match.app_id = "^Alacritty$";
        opacity = 0.9;
      }
      {
        match = {
          app_id = "^dev\\.zellij\\.Zellij$";
          title = "^Zellij$";
          # `--sessions` and `--inbox` panels share app_id with regular session
          # windows, but open with literal title "Zellij" instead of
          # "zellij: <session>".
        };
        default_floating = true;
      }
      {
        match.app_id = "^Waydroid$";
        default_maximize_to_edges = true;
        default_scrolling_extent = 1.0;
      }
      {
        match.app_id = "^com.moonlight_stream.Moonlight$";
        default_maximize_to_edges = true;
        default_scrolling_extent = 1.0;
      }
    ];

    keybinds = specialBinds // workspaceBinds // workspaceIndexBinds // directionBinds;
  }
  // lib.optionalAttrs config.home.env.proxy.enable {
    # The compositor's children need the proxy too.
    environment = config.home.env.proxy.environment;
  };
in
{
  config = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    programs.umbriel = {
      enable = true;
      inherit settings;
    };

    # noctalia writes to an optional include, which has to exist.
    systemd.user.tmpfiles.rules = [
      "f %h/.config/umbriel/noctalia.toml - - - -"
    ];

    home.sessionVariables.NIXOS_OZONE_WL = "1";

    home.packages = with pkgs; [
      adwaita-icon-theme
      fastfetch
      linyinfeng.hexecute
      mirror
      wdisplays
      wl-mirror
      wlr-randr
    ];

    home.global-persistence.directories = [
      ".cache/thumbnails"
      ".config/hexecute"
      ".local/share/applications"
      ".local/share/backgrounds"
      ".local/share/icc"
      ".local/share/Trash"
    ];

    services.kanshi = {
      enable = lib.mkDefault (config.services.kanshi.settings != [ ]);
    };

    services.wluma = {
      # noctalia notification for brightness change is annoying
      enable = false;
      systemd.enable = true;
    };
  };
}
