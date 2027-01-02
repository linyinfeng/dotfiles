{ config, lib, ... }:
{
  options.ports = lib.mkOption {
    type = with lib.types; attrsOf port;
    default = { };
  };

  config = {
    assertions = [
      {
        assertion =
          let
            vals = lib.attrValues config.ports;
            noCollision = l: lib.length (lib.unique l) == lib.length l;
          in
          noCollision vals;
        message = "ports collision";
      }
    ];

    ports = {
      ssh-honeypot = 22;
      dns = 53;
      dhcp-server = 67;
      dhcp-client = 68;
      http = 80;
      bgp = 179;
      https = 443;
      smtp-tls = 465;
      ipsec-ike = 500;
      smtp-starttls = 587;
      dns-over-tls = 853;
      jellyfin-auto-discovery-1 = 1900;
      ssh = 2222;

      pastebin = 3000;
      vaultwarden-http = 3010;
      vaultwarden-websocket = 3011;
      influxdb = 3020;
      loki = 3030;
      grafana = 3040;
      alertmanager = 3050;
      seafile-file-server = 3060;
      hydra = 3070;
      hydra-grpc = 3071;
      hydra-rest = 3072;
      nix-serve = 3080;
      matrix = 3090;
      matrix-manhole = 3091;
      matrix-metrics = 3092;
      matrix-auth = 3093;
      matrix-auth-internal = 3094;
      livekit = 3095;
      lk-jwt-service = 3096;
      livekit-metrics = 3097;
      lk-jwt-service-stelpolva = 3098;
      mautrix-telegram-appservice = 3100;
      garage-rpc = 3110;
      garage-s3 = 3111;
      garage-web = 3112;
      garage-admin = 3113;
      sigv4-proxy = 3120;
      dot-tar = 3130;
      proxy-http = 3140;
      proxy-socks = 3141;
      proxy-mixed = 3142;
      proxy-tproxy = 3143;
      proxy-dns = 3149;
      clash-controller = 3150;
      transmission-rpc = 3160;
      elasticsearch = 3170;
      elasticsearch-node-to-node = 3171;
      bind-http = 3180;
      oranc = 3190;
      hledger-web = 3200;
      syncthing = 3210;
      syncthing-yinfeng = 3211;
      syncthing-discovery = 3220;
      syncthing-transfer = 3230;
      stayrtr = 3240;
      stayrtr-metrics = 3241;
      bird-lg-proxy = 3250;
      bird-lg-frontend = 3251;
      keycloak = 3260;
      qrcp = 3270;
      portal-socks = 3280;
      portal-http = 3281;
      portal-internal = 3282;
      rathole = 3290;
      rathole-ad-hoc = 3291;
      ntfy = 3300;
      atuin = 3310;
      frp = 3320;
      frp-min = 3321;
      frp-xps8930-ssh = 3322;
      frp-max = 3329;
      vlmcsd = 3330;
      jellyfin = 3340;
      jellyfin-https = 3341;
      iperf = 3350;
      typhon = 3360;
      rabbitmq = 3370;
      rabbitmq-management = 3371;
      sicp-staging = 3390;
      ollama = 3400;
      open-webui = 3410;
      fw-proxy-subscription = 3420;
      pocket-id = 3430;
      atticd = 3440;
      nix-cache-overlay = 3450;
      hongbao2026 = 3460;
      turn = 3478;
      filebrowser-agent = 3480;
      ncro = 3490;
      forgejo = 3500;
      pi-web = 3510;
      litellm = 3520;
      llama-cpp = 3530;
      hermes-dashboard = 3541;
      personal-oidc = 3542;
      oidc-pam-metrics = 3543;
      prometheus-node-exporter = 3550;
      prometheus-blackbox-exporter = 3551;
      victoriametrics = 3560;
      victorialogs = 3570;
      vmauth = 3580;
      vmauth-internal = 3581;
      dufs-transmission = 3590;
      frp-transparent-ssh = 3600;

      ipsec-nat-traversal = 4500;
      turn-tls = 5349;
      postgresql = 5432;
      babel = 6696;
      jellyfin-auto-discovery-2 = 7359;
      livekit-rtc-tcp = 7881;
      http-alternative = 8080;
      home-assistant = 8123;
      https-alternative = 8443;
      zerotier = 9993;
      dn42-mesh-min = 19000;
      # interval: no ports here
      dn42-mesh-max = 19999;
      dn42-peer-min = 20000;
      # interval: no ports here
      dn42-peer-max = 23999;
      minecraft-voice = 24454;
      minecraft = 25565;
      minecraft-rcon = 25566;
      minecraft-map = 25567;
      mongodb = 27017; # currently change is not supported in nixpkgs module
      teamspeak-voice = 9987;
      teamspeak-file-transfer = 30033;
      teamspeak-query = 10011;
      syncthing-discovery-yinfeng = 21027; # syncthing default
      syncthing-transfer-yinfeng = 22000; # syncthing default
      tailscale = 41641;
      livekit-rtc-udp-min = 50000;
      # interval: no ports here
      livekit-rtc-udp-max = 51000;
      wireguard = 51820;
      livekit-turn-relay-min = 52000;
      # interval: no ports here
      livekit-turn-relay-max = 53000;
    };
  };
}
