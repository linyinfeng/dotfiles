{
  lib,
  buildNpmPackage,
  esbuild,
}:
buildNpmPackage {
  pname = "zitadel-preuserinfo-worker";
  version = "0.1.0";

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./package.json
      ./package-lock.json
      ./index.js
      ./index.test.js
    ];
  };

  npmDepsHash = "sha256-pBkurzRr+feQmxKru6RuF8zlKd4rpdcL4vdIRRwy0YI=";

  nativeBuildInputs = [ esbuild ];
  buildPhase = ''
    runHook preBuild
    esbuild index.js --bundle --format=esm --platform=browser --target=es2022 --outfile=dist/index.js
    runHook postBuild
  '';

  doCheck = true;
  checkPhase = ''
    runHook preCheck
    node --test index.test.js
    node --input-type=module -e 'import("./dist/index.js").then((m) => { if (typeof m.default?.fetch !== "function") process.exit(1); })'
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 dist/index.js $out/index.js
    runHook postInstall
  '';

  meta = {
    description = "Cloudflare Worker for Zitadel Actions V2 preuserinfo claims";
  };
}
