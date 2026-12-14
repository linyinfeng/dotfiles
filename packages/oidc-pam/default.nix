{
  lib,
  buildGoModule,
  fetchFromGitHub,
  pkg-config,
  binutils,
  linux-pam,
  json_c,
}:
buildGoModule (finalAttrs: {
  pname = "oidc-pam";
  version = "0.5.3";

  src = fetchFromGitHub {
    owner = "scttfrdmn";
    repo = "oidc-pam";
    tag = "v${finalAttrs.version}";
    hash = "sha256-eDuSXOVz8ZkybQDI3qr9STM1dRHMTr2FxHc7aaSjiL0=";
  };

  vendorHash = "sha256-WKYS2LY+fisfzkFM/BMjLN+yXuOi2rUoYVai/XFtOtg=";

  patches = [
    # TODO: Remove once upstream sets Proxy: http.ProxyFromEnvironment on the OIDC HTTP transport.
    ./0001-respect-http-proxy-env.patch
  ];

  postPatch = ''
    patchShebangs scripts/
  '';

  subPackages = [
    "cmd/broker"
    "cmd/oidc-admin"
    "cmd/pam-helper"
  ];

  nativeBuildInputs = [
    pkg-config
    binutils
  ];

  buildInputs = [
    linux-pam
    json_c
  ];

  ldflags = [
    "-s"
    "-w"
    "-X main.version=v${finalAttrs.version}"
  ];

  postBuild = ''
    ./scripts/build-pam-module.sh bin/pam_oidc.so
  '';

  checkPhase = ''
    runHook preCheck
    go test ./pkg/... ./internal/...
    runHook postCheck
  '';

  postInstall = ''
    mv $out/bin/broker $out/bin/oidc-auth-broker
    mv $out/bin/pam-helper $out/bin/oidc-pam-helper
    install -Dm644 bin/pam_oidc.so $out/lib/security/pam_oidc.so
  '';

  meta = {
    description = "OIDC authentication broker and PAM module for Linux Device Flow logins";
    homepage = "https://github.com/scttfrdmn/oidc-pam";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "oidc-admin";
  };
})
