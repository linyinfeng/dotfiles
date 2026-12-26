{
  config,
  lib,
  pkgs,
  ...
}:
let
  cert = config.security.acme.tfCerts."li7g_com";
  endpoint = "${config.lib.self.data.subnets.ostrich-incus.gateway}:8443";
  syncScript = pkgs.writeShellApplication {
    name = "incus-host-cert-sync";
    runtimeInputs = [
      pkgs.curl
      pkgs.jq
      pkgs.openssl
    ];
    text = ''
      expected=$(openssl x509 -in "${cert.certificate}" -noout -fingerprint -sha256)

      current=""
      for _ in 1 2 3 4 5; do
        if current=$(
          openssl s_client -connect "${endpoint}" </dev/null 2>/dev/null \
            | openssl x509 -noout -fingerprint -sha256
        ); then
          break
        fi
        current=""
        sleep 2
      done

      if [ "$current" = "$expected" ]; then
        echo "incus host certificate is already up to date ($expected)"
        exit 0
      fi

      cert_pub=$(openssl x509 -in "${cert.certificate}" -pubkey -noout | openssl sha256)
      key_pub=$(openssl pkey -in "$CREDENTIALS_DIRECTORY/server-key" -pubout | openssl sha256)
      if [ "$cert_pub" != "$key_pub" ]; then
        echo "refusing to push mismatched certificate and private key" >&2
        exit 1
      fi

      jq -n \
        --rawfile cert "${cert.fullChain}" \
        --rawfile key "$CREDENTIALS_DIRECTORY/server-key" \
        '{certificate: $cert, key: $key}' \
      | curl --fail --silent --show-error --noproxy '*' --insecure \
          --connect-timeout 10 --max-time 30 \
          --retry 3 --retry-delay 5 --retry-all-errors \
          --request PUT \
          --cert "$CREDENTIALS_DIRECTORY/client-cert" \
          --key "$CREDENTIALS_DIRECTORY/client-key" \
          --header 'Content-Type: application/json' \
          --data-binary @- \
          "https://${endpoint}/internal/server-certificate" >/dev/null

      echo "updated incus host certificate to $expected"
    '';
  };
in
{
  sops.secrets."acme_li7g_com_private_key_pem".restartUnits = [
    "incus-host-cert-sync.service"
  ];

  systemd.services.incus-host-cert-sync = {
    description = "Sync li7g.com TLS certificate to ostrich IncusOS host";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    restartTriggers = [ cert.fullChain ];
    serviceConfig = {
      Type = "oneshot";
      DynamicUser = true;
      ExecStart = lib.getExe syncScript;
      LoadCredential = [
        "server-key:${cert.key}"
        "client-cert:${config.sops.secrets.incus_client_cert_chain_pem.path}"
        "client-key:${config.sops.secrets.incus_client_private_key_pem.path}"
      ];
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectHome = true;
      ProtectSystem = "strict";
    };
  };

  systemd.timers.incus-host-cert-sync = {
    description = "Periodically verify ostrich IncusOS host TLS certificate";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "daily";
      Persistent = true;
    };
  };
}
