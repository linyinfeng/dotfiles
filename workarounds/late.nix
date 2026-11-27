# Workarounds layered on top of ../flake/nixpkgs.nix, only for packages whose
# upstream fix has not reached nixos-unstable yet.
{
  inputs,
  lib,
  channelsOf,
}:
[
  (
    final: prev:
    let
      # configure only installs the python bindings when `python3` is on PATH;
      # nixpkgs master passes it through nativeBuildInputs instead, so drop this
      # once nixos-unstable catches up.
      fixSpeechd =
        drv:
        drv.overrideAttrs (old: {
          nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ prev.python3 ];
        });
    in
    {
      # The locked LocalSend package omits zlib from its runtime search path.
      # Wrap the cached package to avoid rebuilding the Flutter application.
      # TODO drop once the locked nixpkgs includes the zlib runtime dependency:
      # https://github.com/NixOS/nixpkgs/pull/585411
      localsend = final.symlinkJoin {
        inherit (prev.localsend) pname version meta;
        paths = [ prev.localsend ];
        nativeBuildInputs = [ final.makeWrapper ];
        postBuild = ''
          wrapProgram "$out/bin/localsend_app" \
            --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ final.zlib ]}
        '';
      };
      # Tests invoke rg and ssh-keygen, but upstream omits them from the test
      # inputs. Supply both so the emulated aarch64 build can run the suite.
      rtk = prev.rtk.overrideAttrs (old: {
        nativeCheckInputs = (old.nativeCheckInputs or [ ]) ++ [
          final.openssh
          final.ripgrep
        ];
        # Upstream's fat LTO and single codegen unit make the emulated aarch64
        # build time out. Keep release optimizations and tests, but parallelize
        # code generation without whole-program optimization on this platform.
        env =
          (old.env or { })
          // lib.optionalAttrs prev.stdenv.hostPlatform.isAarch64 {
            CARGO_PROFILE_RELEASE_LTO = "false";
            CARGO_PROFILE_RELEASE_CODEGEN_UNITS = "16";
          };
      });
      shim-unsigned = (channelsOf final).stable.shim-unsigned; # TODO fix
      # rusqlite now links the system sqlite, which viddy does not declare
      # TODO drop once viddy declares sqlite3 in its build inputs
      viddy = prev.viddy.overrideAttrs (old: {
        buildInputs = (old.buildInputs or [ ]) ++ [ prev.sqlite ];
      });
      # the cargo setup hook probes zstd through pkg-config, which terracotta
      # neither declares nor needs otherwise
      # TODO drop once terracotta declares pkg-config and zstd
      terracotta = prev.terracotta.overrideAttrs (old: {
        nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ prev.pkg-config ];
        buildInputs = (old.buildInputs or [ ]) ++ [ prev.zstd ];
      });
      # ncro 2.4.0 links sqlite3 without declaring it, and the cargo setup hook
      # now forces the system copy instead of a vendored one
      # TODO drop once ncro declares sqlite3 (manic-systems/ncro)
      ncro = inputs.ncro.packages.${prev.stdenv.hostPlatform.system}.ncro.overrideAttrs (old: {
        buildInputs = (old.buildInputs or [ ]) ++ [ prev.sqlite ];
      });
      # calibre only runs piper's inference CLI; the default `withTrain` pulls
      # the whole training stack (librosa -> scikit-learn, torch, lightning),
      # and scikit-learn's checks fail on the emulated aarch64 builder.
      calibre =
        (prev.calibre.override {
          # calibre imports speechd's python bindings; patch only its own instance,
          # overriding the package set itself would also rebuild chromium/electron
          speechd-minimal = fixSpeechd prev.speechd-minimal;
          piper-tts = prev.piper-tts.override {
            withTrain = false;
          };
        }).overrideAttrs
          # its install-check suite times out and fails under aarch64 emulation
          # TODO drop once calibre's install checks pass on the emulated aarch64 builder
          (
            old: {
              doInstallCheck = (old.doInstallCheck or false) && !prev.stdenv.hostPlatform.isAarch64;
            }
          );
      # the aarch64 node module links against tpm2-tss, which upstream leaves
      # out of the inputs its ELF fixup resolves against
      chatgpt-unwrapped =
        (prev.callPackage "${inputs.llm-agents}/packages/chatgpt/unwrapped.nix" {
          flake = inputs.llm-agents;
          formatelf = prev.llm-agents.formatelf;
        }).overrideAttrs
          (old: {
            buildInputs =
              (old.buildInputs or [ ]) ++ prev.lib.optionals prev.stdenv.hostPlatform.isLinux [ prev.tpm2-tss ];
          });
      llm-agents = prev.llm-agents // {
        chatgpt = prev.llm-agents.chatgpt.override { inherit (final) chatgpt-unwrapped; };
      };
      vscode = final.symlinkJoin {
        inherit (prev.vscode) pname version meta;
        paths = [ prev.vscode ];
        buildInputs = [ final.makeWrapper ];
        # TODO remove --password-store=gnome-libsecret
        # wait for https://github.com/microsoft/vscode/issues/187338
        postBuild = ''
          wrapProgram "$out/bin/code" \
            --add-flags --password-store=gnome-libsecret
        '';
      };
      # upstream pastebin exports the unwrapped cabal library+executable derivation,
      # pulling GHC and haddock docs (~4.2 GiB) into the runtime closure; call
      # pastebin.nix directly because flake.nix wraps default.nix via pkgs.callPackage.
      # TODO drop once linyinfeng/pastebin applies justStaticExecutables to its package output
      pastebin = final.haskell.lib.compose.justStaticExecutables (
        final.haskellPackages.callPackage "${inputs.pastebin}/pastebin.nix" { }
      );
    }
  )
]
