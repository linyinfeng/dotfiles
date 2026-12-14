{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.lib.self) data;
  inherit (config.networking) hostName;
  grpcPort = config.ports.hydra-grpc;
  restPort = config.ports.hydra-rest;
in
{
  # exposed directly on ports.hydra-grpc with mTLS for remote builders
  services.hydra.queueRunner = {
    grpc.address = "[::]";
    grpc.port = grpcPort;
    rest.port = restPort;
    # emulated aarch64/i686 builds compile single crates silently for hours,
    # which the 1 h silent limit treats as a hang
    # TODO drop once the emulated builders compile every crate within an hour
    settings = {
      maxSilentTime = 6 * 60 * 60;
      buildTimeout = 24 * 60 * 60;
    };
    # builders authenticate with their own host certificate
    mtls = {
      serverCertPath =
        pkgs.writeText "hydra-queue-runner-cert.pem"
          data.hosts.${hostName}.mtls_cert_chain_pem;
      serverKeyPath = config.sops.secrets."mtls_private_key_pem".path;
      clientCaCertPath = pkgs.writeText "hydra-mtls-ca.pem" data.root_ca_cert_pem;
    };
  };
  # the build agent shares this host with the queue runner: skip the public name
  services.hydra-builder.queueRunnerAddr = lib.mkForce "https://[::1]:${toString grpcPort}";

  # only the read-only status and metrics paths: the REST api can also enqueue builds
  services.nginx.virtualHosts."hydra-runner.*" = {
    forceSSL = true;
    inherit (config.security.acme.tfCerts."li7g_com".nginxSettings) sslCertificate sslCertificateKey;
    locations."/status".proxyPass = "http://[::1]:${toString restPort}";
    locations."/metrics".proxyPass = "http://[::1]:${toString restPort}";
    locations."/".extraConfig = "return 404;";
  };

  systemd.services.hydra-queue-runner.serviceConfig.SupplementaryGroups = [
    config.users.groups.nix-access-tokens.name
  ];

  networking.firewall.allowedTCPPorts = [ grpcPort ];
}
