{
  lib,
  stdenvNoCC,
  nodejs,
}:
stdenvNoCC.mkDerivation {
  pname = "zitadel-preuserinfo-worker";
  version = "0.1.0";

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./index.js
      ./index.test.js
    ];
  };

  dontBuild = true;

  nativeCheckInputs = [ nodejs ];
  doCheck = true;
  checkPhase = ''
    runHook preCheck
    node --test index.test.js
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 index.js $out/index.js
    runHook postInstall
  '';

  meta = {
    description = "Cloudflare Worker for Zitadel Actions V2 preuserinfo claims";
  };
}
