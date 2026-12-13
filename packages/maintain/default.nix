{
  lib,
  writeText,
  formats,
  python3Packages,
  makeWrapper,
  installShellFiles,
  age,
  coreutils,
  git,
  nix,
  nix-update,
  nodejs,
  openssh,
  prettier,
  sops,
  yq-go,
  terraform,
  zerotierone,
  syncthing,
  libargon2,
  jq,
  openssl,
  ruby,
  efitools,
  bind,
  xray,
  linyinfeng,
  util-linux,
  mtools,
  curl,
  xorriso,
  qemu,
  swtpm,
  incus,
  OVMFFull,
  p7zip,
  virtio-win,
  wimlib,
  zitadel-preuserinfo-worker,
}:
let
  microsoftSecureBoot = "${linyinfeng.sources.secureboot_objects.src}/PreSignedObjects";
  # TF_VAR_* declared per stage; the wrapper exports only these
  stages = {
    intermediate-ca = { };
    root-ca = {
      "intermediate_ca_outputs_path" = "\${SECRETS_DIR}/terraform/outputs/intermediate-ca.yaml";
    };
    pre-nixos = {
      "intermediate_ca_outputs_path" = "\${SECRETS_DIR}/terraform/outputs/intermediate-ca.yaml";
      "root_ca_outputs_path" = "\${SECRETS_DIR}/terraform/outputs/root-ca.yaml";
      "terraform_input_path" = "\${SECRETS_DIR}/terraform-inputs.yaml";
      "predefined_secrets_path" = "\${SECRETS_DIR}/predefined.yaml";
      "zitadel_preuserinfo_worker_path" = "${zitadel-preuserinfo-worker}/index.js";
    };
    post-nixos = {
      "terraform_input_path" = "\${SECRETS_DIR}/terraform-inputs.yaml";
      # stage interface: the previous stage's encrypted outputs
      "pre_nixos_outputs_path" = "\${SECRETS_DIR}/terraform/outputs/pre-nixos.yaml";
    };
    grafana = {
      "terraform_input_path" = "\${SECRETS_DIR}/terraform-inputs.yaml";
      "predefined_secrets_path" = "\${SECRETS_DIR}/predefined.yaml";
      "pre_nixos_outputs_path" = "\${SECRETS_DIR}/terraform/outputs/pre-nixos.yaml";
    };
    incus-ostrich = { };
  };
  stageOrderList = [
    "pre-nixos"
    "post-nixos"
    "grafana"
  ];
  manualStages = [
    "intermediate-ca"
    "root-ca"
    "incus-ostrich"
  ];
  # eval fails if this list and the registry disagree
  stageOrder =
    assert
      builtins.sort builtins.lessThan (stageOrderList ++ manualStages)
      == builtins.sort builtins.lessThan (builtins.attrNames stages);
    stageOrderList;

  stageRegistry = writeText "terraform-stages.json" (
    builtins.toJSON {
      order = stageOrder;
      manual = manualStages;
      inherit stages;
    }
  );
  sopsConfig = (formats.yaml { }).generate "maintain-sops.yaml" (
    import ../../devshell/sops-yaml.nix { inherit lib; }
  );

  # tools the pipelines shell out to, next to terraform itself
  runtimeTools = [
    age
    bind
    coreutils
    curl
    efitools
    git
    incus
    jq
    libargon2
    linyinfeng.incusos-flasher
    mtools
    nix
    nix-update
    nodejs
    openssh
    openssl
    p7zip
    prettier
    qemu
    ruby
    sops
    swtpm
    syncthing
    terraform
    util-linux
    wimlib
    xorriso
    xray
    yq-go
    zerotierone
  ];
in
python3Packages.buildPythonApplication {
  pname = "maintain";
  version = "0-unstable";

  pyproject = true;
  src = ./.;

  build-system = [ python3Packages.hatchling ];
  dependencies = [
    python3Packages.cryptography
    python3Packages.rich
    python3Packages.typer
  ];

  nativeBuildInputs = [
    makeWrapper
    installShellFiles
  ];
  doCheck = false;

  postInstall = ''
    install -Dm644 ${stageRegistry} $out/share/maintain/terraform-stages.json
  '';

  postFixup = ''
    wrapProgram $out/bin/maintain \
      --prefix PATH : ${lib.makeBinPath runtimeTools} \
      --set MAINTAIN_STAGE_REGISTRY ${stageRegistry} \
      --set MAINTAIN_SOPS_CONFIG ${sopsConfig} \
      --set MAINTAIN_SECUREBOOT_MICROSOFT ${microsoftSecureBoot} \
      --set MAINTAIN_WINDOWS_FIRMWARE ${OVMFFull.firmware} \
      --set MAINTAIN_WINDOWS_VARIABLES ${OVMFFull.variablesMs} \
      --set MAINTAIN_WINDOWS_DRIVERS ${virtio-win}

    installShellCompletion --cmd maintain \
      --bash <($out/bin/maintain completion bash) \
      --fish <($out/bin/maintain completion fish)
  '';

  meta = {
    description = "maintenance CLI for this repository";
    mainProgram = "maintain";
  };
}
