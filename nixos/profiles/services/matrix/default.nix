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
          };
        };

        # trust the default key server matrix.org
        suppress_key_server_warning = true;

        enable_search = true;
        dynamic_thumbnails = true;
        allow_public_rooms_over_federation = true;

        enable_registration = true;
        registration_requires_token = true;
        registrations_require_3pid = [ "email" ];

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
                compress = true;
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

    systemd.services.matrix-synapse = {
      after = [ "postgresql.service" ];
      restartTriggers = [ config.sops.templates."synapse-extra-config".file ];
    };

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

  # oidc
  {
    services.matrix-synapse.settings.oidc_providers = [
      {
        allow_existing_users = true;
        idp_id = "zitadel";
        idp_name = "Zitadel";
        issuer = config.lib.self.data.zitadel_issuer;
        client_id = config.lib.self.data.zitadel_synapse_client_id;
        client_secret_path = config.sops.secrets."zitadel_synapse_client_secret".path;
        scopes = [
          "openid"
          "profile"
        ];
        user_mapping_provider = {
          config = {
            # matrix localparts must be lowercase
            localpart_template = "{{ user.preferred_username | lower }}";
            display_name_template = "{{ user.name }}";
          };
        };
      }
    ];
    sops.secrets."zitadel_synapse_client_secret" = {
      terraformOutput.enable = true;
      owner = config.users.users.matrix-synapse.name;
      restartUnits = [ "matrix-synapse.service" ];
    };
  }

  # mautrix-telegram
  # disabled due to broken
  (lib.mkIf false {
    services.mautrix-telegram = {
      enable = true;
      registerToSynapse = false; # manual registration for flexible deployment
      environmentFile = config.sops.templates."mautrix-telegram-config".path;
      serviceDependencies = [ "matrix-synapse.service" ];
      settings = {
        homeserver = {
          address = "http://127.0.0.1:${toString config.ports.matrix}";
          domain = "li7g.com";
        };
        appservice = {
          id = "telegram";
          address = "http://127.0.0.1:${toString config.ports.mautrix-telegram-appservice}";
          database = "postgres:///mautrix-telegram?host=/run/postgresql";
          hostname = "127.0.0.1";
          port = config.ports.mautrix-telegram-appservice;
          provisioning.enabled = false;
        };
        bridge = {
          public_portals = true;
          delivery_error_reports = true;
          animated_sticker = {
            target = "webp"; # require ffmpeg in path
            convert_from_webm = true;
          };
          permissions = {
            "*" = "relaybot";
            "@yinfeng:li7g.com" = "admin";
          };
          encryption = {
            allow = true;
          };
        };
        telegram = {
          # app id and hash from Fedora telegram-desktop
          api_id = 611335;
          api_hash = "d524b414d21f4d37f08684c1df41ac9c";
          device_info = {
            app_version = pkgs.telegram-desktop.version;
          };
        };
        logging = {
          loggers = {
            mau.level = "WARNING";
            telethon.level = "WARNING";
          };
        };
      };
    };

    systemd.services.mautrix-telegram = {
      path = with pkgs; [
        ffmpeg-full # for animated sticker conversion
      ];
      restartTriggers = [ config.sops.templates."mautrix-telegram-config".file ];
    };

    sops.templates."mautrix-telegram-config".content = ''
      MAUTRIX_TELEGRAM_APPSERVICE_AS_TOKEN=${
        config.sops.placeholder."mautrix_telegram_appservice_as_token"
      }
      MAUTRIX_TELEGRAM_APPSERVICE_HS_TOKEN=${
        config.sops.placeholder."mautrix_telegram_appservice_hs_token"
      }
      MAUTRIX_TELEGRAM_TELEGRAM_BOT_TOKEN=${config.sops.placeholder."telegram_bot_matrix_bridge"}
    '';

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
        url = "http://localhost:${toString config.ports.mautrix-telegram-appservice}";
        as_token = config.sops.placeholder."mautrix_telegram_appservice_as_token";
        hs_token = config.sops.placeholder."mautrix_telegram_appservice_hs_token";
        sender_localpart = "mautrix-telegram";
        rate_limited = false;
        de.sorunome.msc2409.push_ephemeral = true;
        push_ephemeral = true;
        namespaces = {
          users = [
            {
              exclusive = true;
              regex = "@telegram_.*:li7g\\.com";
            }
            {
              exclusive = true;
              regex = "@telegrambot:li7g\.com";
            }
          ];
          rooms = [ ];
          aliases = [
            {
              exclusive = true;
              regex = "\\#telegram_.*:li7g\\.com";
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
    sops.secrets."telegram_bot_matrix_bridge" = {
      predefined.enable = true;
      restartUnits = [ "mautrix-telegram.service" ];
    };

    systemd.services.mautrix-telegram.after = [ "postgresql.service" ];
    services.postgresql = {
      ensureDatabases = [ "mautrix-telegram" ];
      ensureUsers = [
        {
          name = "mautrix-telegram";
          ensureDBOwnership = true;
        }
      ];
    };
  })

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

  # matrix-qq
  {
    # the matrix-qq service is hosted on another host

    services.matrix-synapse.settings.app_service_config_files = [
      config.sops.templates."matrix-qq-registration".path
    ];
    systemd.services.matrix-synapse.restartTriggers = [
      config.sops.templates."matrix-qq-registration".file
    ];
    sops.templates."matrix-qq-registration" = {
      owner = "matrix-synapse";
      content = builtins.toJSON {
        id = "qq";
        url = "https://matrix-qq.ts.li7g.com";
        as_token = config.sops.placeholder."matrix_qq_appservice_as_token";
        hs_token = config.sops.placeholder."matrix_qq_appservice_hs_token";
        sender_localpart = "qq";
        rate_limited = false;
        de.sorunome.msc2409.push_ephemeral = true;
        push_ephemeral = true;
        namespaces = {
          users = [
            {
              exclusive = true;
              regex = "^@qqbot:li7g\.com$";
            }
            {
              exclusive = true;
              regex = "^@_qq_.*:li7g\.com$";
            }
          ];
        };
      };
    };

    sops.secrets."matrix_qq_appservice_as_token" = {
      terraformOutput.enable = true;
      restartUnits = [ "matrix-synapse.service" ];
    };
    sops.secrets."matrix_qq_appservice_hs_token" = {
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
