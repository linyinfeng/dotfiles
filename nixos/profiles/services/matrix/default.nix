{
  config,
  lib,
  pkgs,
  ...
}:
let
  sable-web-config = pkgs.runCommand "sable-web-config" { } ''
    mkdir -p $out
    "${pkgs.jq}/bin/jq" -s ".[0] * .[1]" \
      "${pkgs.linyinfeng.sable-web}/config.json" \
      ${./mixin-config.json} \
      > $out/config.json
  '';
  ketesa-config = pkgs.writeTextDir "config.json" (
    builtins.toJSON {
      restrictBaseUrl = "https://matrix.li7g.com";
    }
  );
  s3MediaBucket = "matrix-media";
  s3MediaEndpoint = "https://s3.li7g.com";
  s3MediaRegion = "garage";
  localMediaCacheDays = 14;
  pruneLocalMediaScript = pkgs.writeShellApplication {
    name = "matrix-synapse-prune-local-media";
    runtimeInputs = [
      pkgs.findutils
      pkgs.rclone
    ];
    text = ''
      export RCLONE_CONFIG_GARAGE_TYPE=s3
      export RCLONE_CONFIG_GARAGE_PROVIDER=Other
      export RCLONE_CONFIG_GARAGE_ENV_AUTH=false
      export RCLONE_CONFIG_GARAGE_ENDPOINT="${s3MediaEndpoint}"
      export RCLONE_CONFIG_GARAGE_REGION="${s3MediaRegion}"
      export RCLONE_CONFIG_GARAGE_FORCE_PATH_STYLE=false
      export RCLONE_CONFIG_GARAGE_ACCESS_KEY_ID
      export RCLONE_CONFIG_GARAGE_SECRET_ACCESS_KEY
      RCLONE_CONFIG_GARAGE_ACCESS_KEY_ID="$(<"$CREDENTIALS_DIRECTORY/key-id")"
      RCLONE_CONFIG_GARAGE_SECRET_ACCESS_KEY="$(<"$CREDENTIALS_DIRECTORY/access-key")"

      media_store="${config.services.matrix-synapse.dataDir}/media_store"
      local_content="$media_store/local_content"
      if [ -d "$local_content" ]; then
        rclone move \
          --config /dev/null \
          --no-traverse \
          --min-age "${toString localMediaCacheDays}d" \
          --size-only \
          --transfers 1 \
          --checkers 2 \
          --tpslimit 4 \
          --delete-empty-src-dirs \
          "$local_content" "garage:${s3MediaBucket}/local_content"
      fi

      # Local thumbnails are regenerable caches (dynamic_thumbnails = true);
      # prune old local copies directly to avoid storing tens of thousands of
      # cold thumbnail objects in Garage's LMDB metadata.
      local_thumbnails="$media_store/local_thumbnails"
      if [ -d "$local_thumbnails" ]; then
        find "$local_thumbnails" -type f -mtime "+${toString localMediaCacheDays}" -delete
        find "$local_thumbnails" -mindepth 1 -type d -empty -delete
      fi
    '';
  };
in
lib.mkMerge [
  # matrix-synapse
  {
    services.matrix-synapse = {
      enable = true;
      withJemalloc = true;
      plugins = [
        pkgs.matrix-synapse-plugins.matrix-synapse-s3-storage-provider
      ];
      settings = {
        server_name = "li7g.com";
        public_baseurl = "https://matrix.li7g.com";
        admin_contact = "mailto:lin.yinfeng@outlook.com";
        signing_key_path = config.sops.secrets."synapse_signing_key".path;
        max_upload_size = "50M";
        enable_metrics = true;

        database = {
          name = "psycopg2";
          args = {
            # local database
            database = "matrix-synapse";
            cp_min = 5;
            cp_max = 15;
          };
        };

        presence.enabled = false;
        event_cache_size = "40K";
        caches = {
          per_cache_factors = {
            get_current_hosts_in_room = 2.0;
            get_destination_retry_timings = 2.0;
            get_references_for_event = 2.0;
            get_applicable_edit = 2.0;
            get_thread_summary = 2.0;
            get_thread_participated = 2.0;
          };
        };

        # trust the default key server matrix.org
        suppress_key_server_warning = true;

        enable_search = false;
        dynamic_thumbnails = true;
        allow_public_rooms_over_federation = true;

        enable_registration = false;

        experimental_features = {
          msc4075_enabled = true;
          msc4143_enabled = true;
          msc4354_enabled = true;
          msc4502_enabled = true;
          msc4512_enabled = true;
        };
        max_event_delay_duration = "24h";
        rc_delayed_event_mgmt = {
          per_second = 1;
          burst_count = 20;
        };
        matrix_rtc = {
          transports = [
            {
              type = "m.livekit";
              url = "wss://rtc.li7g.com/livekit/sfu";
            }
            {
              type = "livekit";
              url = "wss://rtc.li7g.com/livekit/sfu";
              livekit_service_url = "https://rtc.li7g.com/livekit/jwt";
            }
          ];
          advertise_msc4195_stable = true;
        };

        media_retention = {
          # no retention for local media to keep stickers
          # local_media_lifetime = "180d";
          remote_media_lifetime = "14d";
        };

        listeners = [
          {
            bind_addresses = [ "127.0.0.1" ];
            port = config.ports.matrix;
            tls = false;
            type = "http";
            x_forwarded = true;
            resources = [
              {
                compress = false;
                names = [
                  "client"
                  "federation"
                ];
              }
            ];
          }
          {
            bind_addresses = [ "127.0.0.1" ];
            port = config.ports.matrix-metrics;
            tls = false;
            type = "metrics";
            resources = [ ];
          }
        ];
      };
      extraConfigFiles = [
        # configurations with secrets
        config.sops.templates."synapse-extra-config".path
      ];
    };

    sops.templates."synapse-extra-config" = {
      owner = "matrix-synapse";
      content = builtins.toJSON {
        email = {
          smtp_host = "smtp.li7g.com";
          smtp_user = "matrix@li7g.com";
          notif_from = "matrix@li7g.com";
          force_tls = true;
          smtp_pass = config.sops.placeholder."mail_password";
        };
        matrix_authentication_service = {
          enabled = true;
          endpoint = "http://127.0.0.1:${toString config.ports.matrix-auth}/";
          secret = config.sops.placeholder."mas_synapse_secret";
        };
        media_storage_providers = [
          {
            module = "s3_storage_provider.S3StorageProviderBackend";
            store_local = true;
            store_remote = false;
            store_synchronous = false;
            config = {
              bucket = s3MediaBucket;
              region_name = s3MediaRegion;
              endpoint_url = s3MediaEndpoint;
              threadpool_size = 4;
              access_key_id = config.sops.placeholder."garage_matrix_media_key_id";
              secret_access_key = config.sops.placeholder."garage_matrix_media_access_key";
            };
          }
        ];
      };
    };

    systemd.services.matrix-synapse-prune-local-media = {
      description = "Prune locally cached Matrix Synapse local media verified in S3";
      after = [
        "matrix-synapse.service"
        "network-online.target"
        "nss-lookup.target"
      ];
      wants = [ "network-online.target" ];
      serviceConfig = {
        Type = "oneshot";
        User = "matrix-synapse";
        Group = "matrix-synapse";
        ExecStart = lib.getExe pruneLocalMediaScript;
        LoadCredential = [
          "key-id:${config.sops.secrets."garage_matrix_media_key_id".path}"
          "access-key:${config.sops.secrets."garage_matrix_media_access_key".path}"
        ];
      };
    };
    systemd.timers.matrix-synapse-prune-local-media = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "daily";
        RandomizedDelaySec = "30m";
        Persistent = true;
      };
    };

    systemd.services.matrix-synapse-compress-state = {
      description = "Compress Matrix Synapse state_groups_state table";
      after = [
        "postgresql.service"
        "matrix-synapse.service"
      ];
      requires = [ "postgresql.service" ];
      serviceConfig = {
        Type = "oneshot";
        User = "matrix-synapse";
        Group = "matrix-synapse";
        Nice = 19;
        IOSchedulingClass = "idle";
        ExecStart = lib.escapeShellArgs [
          (lib.getExe' pkgs.rust-synapse-compress-state "synapse_auto_compressor")
          "-p"
          "host=/run/postgresql user=matrix-synapse dbname=matrix-synapse"
          "-c"
          "500"
          "-n"
          "100"
        ];
      };
    };
    systemd.timers.matrix-synapse-compress-state = {
      # Experimental tool modifying Synapse DB internals; run the oneshot service manually after backup if needed.
      enable = false;
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "weekly";
        RandomizedDelaySec = "1h";
        Persistent = true;
      };
    };

    systemd.services.matrix-synapse = {
      after = [ "postgresql.service" ];
      restartTriggers = [ config.sops.templates."synapse-extra-config".file ];
    };

    environment.systemPackages = [ pkgs.rust-synapse-compress-state ];

    services.vector.promScrapes.synapse = {
      endpoint = "http://127.0.0.1:${toString config.ports.matrix-metrics}/_synapse/metrics";
      after = [ "matrix-synapse.service" ];
    };
    services.postgresql = {
      ensureDatabases = [
        "matrix-synapse" # TODO locale problem
      ];
      ensureUsers = [
        {
          name = "matrix-synapse";
          ensureDBOwnership = true;
        }
      ];
    };
  }

  # mautrix-telegram
  {
    users.users.mautrix-telegram = {
      isSystemUser = true;
      group = "mautrix-telegram";
      home = "/var/lib/mautrix-telegram";
      description = "Mautrix-Telegram bridge user";
    };
    users.groups.mautrix-telegram = { };

    sops.templates."mautrix-telegram-config.yaml" = {
      owner = "mautrix-telegram";
      mode = "0400";
      content = builtins.toJSON {
        network = {
          # app id and hash from Fedora telegram-desktop
          api_id = 611335;
          api_hash = "d524b414d21f4d37f08684c1df41ac9c";
          device_info = {
            device_model = "mautrix-telegram";
            app_version = pkgs.telegram-desktop.version;
          };
          animated_sticker = {
            target = "webp"; # requires ffmpeg + lottieconverter in PATH
            convert_from_webm = true;
          };
          displayname_template = "{{ if .Deleted }}Deleted account {{ .UserID }}{{ else }}{{ .FullName }}{{ end }}";
        };
        bridge = {
          command_prefix = "!tg";
          relay = {
            enabled = true;
            admin_only = true;
            default_relays = [ "5455158082" ];
          };
          portal_create_filter = {
            always_deny_from_login = [ "5455158082" ];
          };
          permissions = {
            "*" = "relay";
            "@telegram-relay:li7g.com" = "user";
            "@yinfeng:li7g.com" = "admin";
          };
        };
        database = {
          type = "postgres";
          uri = "postgres:///mautrix-telegram?host=/run/postgresql";
        };
        homeserver = {
          address = "http://127.0.0.1:${toString config.ports.matrix}";
          domain = "li7g.com";
          software = "standard";
        };
        appservice = {
          address = "http://127.0.0.1:${toString config.ports.mautrix-telegram-appservice}";
          hostname = "127.0.0.1";
          port = config.ports.mautrix-telegram-appservice;
          id = "telegram";
          bot = {
            username = "telegrambot";
            displayname = "Telegram Bridge Bot";
          };
          ephemeral_events = true;
          as_token = config.sops.placeholder."mautrix_telegram_appservice_as_token";
          hs_token = config.sops.placeholder."mautrix_telegram_appservice_hs_token";
          username_template = "telegram_{{.}}";
        };
        matrix = {
          message_error_notices = true;
        };
        provisioning = {
          shared_secret = "disable";
        };
        public_media = {
          enabled = false;
          signing_key = "";
        };
        direct_media = {
          enabled = false;
          server_key = "";
        };
        double_puppet = {
          servers = { };
          secrets = { };
        };
        encryption = {
          allow = true;
          default = false;
          require = false;
          appservice = false;
          msc4190 = true;
          self_sign = true;
          pickle_key = config.sops.placeholder."mautrix_telegram_pickle_key";
        };
        logging = {
          min_level = "info";
          writers = [
            {
              type = "stdout";
              format = "pretty-colored";
              time_format = " ";
            }
          ];
        };
      };
    };

    # TODO replace custom unit once nixpkgs migrates services.mautrix-telegram (or services.mautrix.bridges) to Go bridgev2
    systemd.services.mautrix-telegram = {
      description = "Mautrix-Telegram, a Matrix-Telegram hybrid puppeting/relaybot bridge";
      wantedBy = [ "multi-user.target" ];
      wants = [
        "network-online.target"
        "matrix-synapse.service"
      ];
      after = [
        "network-online.target"
        "postgresql.service"
        "matrix-synapse.service"
      ];
      requires = [ "postgresql.service" ];
      path = with pkgs; [
        ffmpeg-full
        lottieconverter
      ];
      restartTriggers = [ config.sops.templates."mautrix-telegram-config.yaml".file ];
      serviceConfig = {
        User = "mautrix-telegram";
        Group = "mautrix-telegram";
        Type = "simple";
        StateDirectory = "mautrix-telegram";
        WorkingDirectory = "/var/lib/mautrix-telegram";
        ExecStart = lib.escapeShellArgs [
          (lib.getExe pkgs.linyinfeng.mautrix-telegram)
          "--config"
          config.sops.templates."mautrix-telegram-config.yaml".path
          "--no-update"
        ];
        Restart = "on-failure";
        RestartSec = "30s";

        LockPersonality = true;
        NoNewPrivileges = true;
        PrivateDevices = true;
        PrivateTmp = true;
        ProtectClock = true;
        ProtectControlGroups = true;
        ProtectHome = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectSystem = "strict";
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        SystemCallArchitectures = "native";
        SystemCallErrorNumber = "EPERM";
        SystemCallFilter = [ "@system-service" ];
        UMask = "0077";
      };
    };

    services.matrix-synapse.settings.app_service_config_files = [
      config.sops.templates."mautrix-telegram-registration".path
    ];
    systemd.services.matrix-synapse.restartTriggers = [
      config.sops.templates."mautrix-telegram-registration".file
    ];
    sops.templates."mautrix-telegram-registration" = {
      owner = "matrix-synapse";
      content = builtins.toJSON {
        id = "telegram";
        url = "http://127.0.0.1:${toString config.ports.mautrix-telegram-appservice}";
        as_token = config.sops.placeholder."mautrix_telegram_appservice_as_token";
        hs_token = config.sops.placeholder."mautrix_telegram_appservice_hs_token";
        sender_localpart = "mautrix-telegram";
        rate_limited = false;
        "de.sorunome.msc2409.push_ephemeral" = true;
        receive_ephemeral = true;
        "io.element.msc4190" = true;
        namespaces = {
          users = [
            {
              exclusive = true;
              regex = "^@telegram_.*:li7g\\.com$";
            }
            {
              exclusive = true;
              regex = "^@telegrambot:li7g\\.com$";
            }
          ];
          rooms = [ ];
          aliases = [
            {
              exclusive = true;
              regex = "^#telegram_.*:li7g\\.com$";
            }
          ];
        };
      };
    };
    sops.secrets."mautrix_telegram_appservice_as_token" = {
      terraformOutput.enable = true;
      restartUnits = [
        "matrix-synapse.service"
        "mautrix-telegram.service"
      ];
    };
    sops.secrets."mautrix_telegram_appservice_hs_token" = {
      terraformOutput.enable = true;
      restartUnits = [
        "matrix-synapse.service"
        "mautrix-telegram.service"
      ];
    };
    sops.secrets."mautrix_telegram_pickle_key" = {
      terraformOutput.enable = true;
      restartUnits = [ "mautrix-telegram.service" ];
    };

    services.postgresql = {
      ensureDatabases = [ "mautrix-telegram" ];
      ensureUsers = [
        {
          name = "mautrix-telegram";
          ensureDBOwnership = true;
        }
      ];
    };
  }

  # njulug-bridge
  {
    #the njulug-bridge is hosted on another host

    services.matrix-synapse.settings.app_service_config_files = [
      config.sops.templates."matrix-njulug-bridge-registration".path
    ];
    systemd.services.matrix-synapse.restartTriggers = [
      config.sops.templates."matrix-njulug-bridge-registration".file
    ];
    sops.templates."matrix-njulug-bridge-registration" = {
      owner = "matrix-synapse";
      content = builtins.toJSON {
        id = "njulug-tri-bridge";
        url = "https://tri-lug.chr.fan";
        as_token = config.sops.placeholder."matrix_njulug_appservice_as_token";
        hs_token = config.sops.placeholder."matrix_njulug_appservice_hs_token";
        sender_localpart = "njulug-bridgebot";
        namespaces = {
          users = [
            {
              exclusive = true;
              regex = "^@_njulug_.*:li7g\.com$";
            }
          ];
        };
        rate_limited = false;
        de.sorunome.msc2409.push_ephemeral = true;
        push_ephemeral = true;
      };
    };

    sops.secrets."matrix_njulug_appservice_as_token" = {
      terraformOutput.enable = true;
      restartUnits = [ "matrix-synapse.service" ];
    };
    sops.secrets."matrix_njulug_appservice_hs_token" = {
      terraformOutput.enable = true;
      restartUnits = [ "matrix-synapse.service" ];
    };
  }

  # lk-jwt-service
  {
    services.matrix-synapse.settings.app_service_config_files = [
      config.sops.templates."matrix-lk-jwt-service-registration".path
    ];
    systemd.services.matrix-synapse.restartTriggers = [
      config.sops.templates."matrix-lk-jwt-service-registration".file
    ];
    sops.templates."matrix-lk-jwt-service-registration" = {
      owner = "matrix-synapse";
      content = builtins.toJSON {
        id = "lk-jwt-service";
        as_token = config.sops.placeholder."lk_jwt_appservice_as_token";
        hs_token = config.sops.placeholder."lk_jwt_appservice_hs_token";
        sender_localpart = "_lk_jwt_service";
        namespaces = {
          users = [
            {
              exclusive = false;
              regex = ".*";
            }
          ];
        };
        url = null;
        "io.element.msc4502.scopes" = [
          "urn:matrix:client:io.element.msc4502:rooms:is_joined"
        ];
        "io.element.msc4512.proxy_prefix" = "rtc/livekit";
        "io.element.msc4512.proxy_url" = "https://rtc.li7g.com/livekit/jwt";
      };
    };

    sops.secrets."lk_jwt_appservice_as_token" = {
      terraformOutput.enable = true;
      restartUnits = [ "matrix-synapse.service" ];
    };
    sops.secrets."lk_jwt_appservice_hs_token" = {
      terraformOutput.enable = true;
      restartUnits = [ "matrix-synapse.service" ];
    };
  }

  # secrets
  {
    sops.secrets."synapse_signing_key" = {
      predefined.enable = true;
      owner = "matrix-synapse";
      restartUnits = [ "matrix-synapse.service" ];
    };
    sops.secrets."mail_password" = {
      terraformOutput.enable = true;
      restartUnits = [ "matrix-synapse.service" ];
    };
    sops.secrets."garage_matrix_media_key_id" = {
      terraformOutput.enable = true;
      restartUnits = [ "matrix-synapse.service" ];
    };
    sops.secrets."garage_matrix_media_access_key" = {
      terraformOutput.enable = true;
      restartUnits = [ "matrix-synapse.service" ];
    };
  }

  # reverse proxy
  {
    services.nginx.virtualHosts."matrix.*" = {
      forceSSL = true;
      inherit (config.security.acme.tfCerts."li7g_com".nginxSettings) sslCertificate sslCertificateKey;
      locations."~ ^/_matrix/client/(.*)/(login|logout|refresh)" = {
        proxyPass = "http://127.0.0.1:${toString config.ports.matrix-auth}";
      };
      locations."/_matrix" = {
        proxyPass = "http://127.0.0.1:${toString config.ports.matrix}";
        extraConfig = ''
          client_max_body_size 50M;
          proxy_request_buffering off;
        '';
      };
      locations."/_synapse" = {
        proxyPass = "http://127.0.0.1:${toString config.ports.matrix}";
      };
      locations."/" = {
        root = pkgs.linyinfeng.sable-web;
        tryFiles = "$uri $uri.html $uri/ /404.html";
      };
      locations."/_app/immutable/" = {
        root = pkgs.linyinfeng.sable-web;
        tryFiles = "$uri =404";
        extraConfig = ''
          add_header Cache-Control "public, max-age=31536000, immutable";
        '';
      };
      locations."= /index.html" = {
        root = pkgs.linyinfeng.sable-web;
        extraConfig = ''
          add_header Cache-Control "no-cache";
        '';
      };
      locations."= /404.html" = {
        root = pkgs.linyinfeng.sable-web;
        extraConfig = ''
          add_header Cache-Control "no-cache";
        '';
      };
      locations."= /config.json" = {
        root = sable-web-config;
        extraConfig = ''
          add_header Cache-Control "no-cache";
        '';
      };
    };
    passthru.sable-web-config = sable-web-config;
  }

  # synapse admin (ketesa)
  {
    services.nginx.virtualHosts."synapse-admin.*" = {
      forceSSL = true;
      inherit (config.security.acme.tfCerts."li7g_com".nginxSettings) sslCertificate sslCertificateKey;
      locations."/" = {
        root = pkgs.ketesa;
        tryFiles = "$uri $uri/ /index.html";
      };
      locations."= /config.json" = {
        root = ketesa-config;
        extraConfig = ''
          add_header Cache-Control "no-cache";
        '';
      };
    };
  }

  # matrix authentication service (MAS)
  {
    services.matrix-authentication-service = {
      enable = true;
      createDatabase = true;
      credentials = {
        "mas-encryption-key" = config.sops.secrets."mas_encryption_key".path;
        "mas-signing-key-rsa" = config.sops.secrets."mas_signing_key_rsa".path;
        "mas-signing-key-ec" = config.sops.secrets."mas_signing_key_ec".path;
        "mas-synapse-secret" = config.sops.secrets."mas_synapse_secret".path;
        "zitadel-mas-client-secret" = config.sops.secrets."zitadel_mas_client_secret".path;
      };
      extraConfigFiles = [
        config.sops.templates."mas-extra-config".path
      ];
      settings = {
        http = {
          public_base = "https://matrix-auth.li7g.com/";
          issuer = "https://matrix-auth.li7g.com/";
          trusted_proxies = [
            "127.0.0.1/8"
            "::1/128"
          ];
          listeners = [
            {
              name = "web";
              resources = [
                { name = "discovery"; }
                { name = "human"; }
                { name = "oauth"; }
                { name = "compat"; }
                { name = "graphql"; }
                { name = "assets"; }
              ];
              binds = [
                {
                  host = "127.0.0.1";
                  port = config.ports.matrix-auth;
                }
              ];
              proxy_protocol = false;
            }
            {
              name = "internal";
              resources = [
                { name = "health"; }
                { name = "prometheus"; }
              ];
              binds = [
                {
                  host = "127.0.0.1";
                  port = config.ports.matrix-auth-internal;
                }
              ];
              proxy_protocol = false;
            }
          ];
        };
        secrets = {
          encryption_file = "\${CREDENTIALS_DIRECTORY}/mas-encryption-key";
          keys = [
            {
              kid = "rsa-1";
              key_file = "\${CREDENTIALS_DIRECTORY}/mas-signing-key-rsa";
            }
            {
              kid = "ec-1";
              key_file = "\${CREDENTIALS_DIRECTORY}/mas-signing-key-ec";
            }
          ];
        };
        matrix = {
          kind = "synapse";
          homeserver = "li7g.com";
          endpoint = "http://127.0.0.1:${toString config.ports.matrix}/";
          secret_file = "\${CREDENTIALS_DIRECTORY}/mas-synapse-secret";
        };
        passwords = {
          enabled = true;
          schemes = [
            {
              version = 1;
              algorithm = "bcrypt";
              unicode_normalization = true;
            }
            {
              version = 2;
              algorithm = "argon2id";
            }
          ];
          minimum_complexity = 3;
        };
        account = {
          password_registration_enabled = true;
          password_registration_email_required = true;
          registration_token_required = true;
          password_change_allowed = true;
          password_recovery_enabled = true;
          email_change_allowed = true;
          displayname_change_allowed = true;
        };
        email = {
          from = ''"Matrix" <matrix@li7g.com>'';
          reply_to = ''"Matrix" <matrix@li7g.com>'';
          transport = "smtp";
          mode = "tls";
          hostname = "smtp.li7g.com";
          port = 465;
          username = "matrix@li7g.com";
        };
        telemetry.metrics.exporter = "prometheus";
        upstream_oauth2.providers = [
          {
            id = "01KB9Q7Y2M4N8P3R6S9T2V5W8X";
            synapse_idp_id = "oidc-zitadel";
            human_name = "Zitadel";
            issuer = config.lib.self.data.zitadel_issuer;
            client_id = config.lib.self.data.zitadel_mas_client_id;
            client_secret_file = "\${CREDENTIALS_DIRECTORY}/zitadel-mas-client-secret";
            token_endpoint_auth_method = "client_secret_basic";
            scope = "openid profile email";
            claims_imports = {
              localpart = {
                action = "require";
                template = "{{ user.preferred_username | lower }}";
              };
              displayname = {
                action = "suggest";
                template = "{{ user.name }}";
              };
              email = {
                action = "suggest";
                template = "{{ user.email }}";
              };
            };
          }
        ];
      };
    };

    sops.templates."mas-extra-config".content = builtins.toJSON {
      email.password = config.sops.placeholder."mail_password";
    };

    sops.secrets = {
      "mas_encryption_key" = {
        terraformOutput.enable = true;
        restartUnits = [ "matrix-authentication-service.service" ];
      };
      "mas_synapse_secret" = {
        terraformOutput.enable = true;
        restartUnits = [
          "matrix-authentication-service.service"
          "matrix-synapse.service"
        ];
      };
      "mas_signing_key_rsa" = {
        terraformOutput.enable = true;
        restartUnits = [ "matrix-authentication-service.service" ];
      };
      "mas_signing_key_ec" = {
        terraformOutput.enable = true;
        restartUnits = [ "matrix-authentication-service.service" ];
      };
      "zitadel_mas_client_secret" = {
        terraformOutput.enable = true;
        restartUnits = [ "matrix-authentication-service.service" ];
      };
    };

    systemd.services.matrix-authentication-service.restartTriggers = [
      config.sops.templates."mas-extra-config".file
    ];

    services.nginx.virtualHosts."matrix-auth.*" = {
      forceSSL = true;
      inherit (config.security.acme.tfCerts."li7g_com".nginxSettings) sslCertificate sslCertificateKey;
      locations."/" = {
        proxyPass = "http://127.0.0.1:${toString config.ports.matrix-auth}";
      };
    };

    services.vector.promScrapes.mas = {
      endpoint = "http://127.0.0.1:${toString config.ports.matrix-auth-internal}/metrics";
      after = [ "matrix-authentication-service.service" ];
    };
  }
]
