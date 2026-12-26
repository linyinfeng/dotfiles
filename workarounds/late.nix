# Workarounds layered on top of ../flake/nixpkgs.nix, only for packages whose
# upstream fix has not reached nixos-unstable yet.
{ lib }:
[
  (final: prev: {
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
    # calibre only runs piper's inference CLI; the default `withTrain` pulls
    # the whole training stack (librosa -> scikit-learn, torch, lightning),
    # and scikit-learn's checks fail on the emulated aarch64 builder.
    calibre =
      (prev.calibre.override {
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
    # TODO drop once zellij terminal follows OS light/dark appearance upstream
    # wait for https://github.com/zellij-org/zellij/issues/6004
    # and https://github.com/zellij-org/zellij/pull/5921
    zellij-unwrapped = prev.zellij-unwrapped.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [
        ../patches/zellij-terminal-follow-system-theme.patch
      ];
    });
    linyinfeng = prev.linyinfeng // {
      # TODO drop once upstream mautrix-telegram converts animated WebP images and
      # stickers to Telegram-playable animations/webm instead of raw file uploads
      # and sniffs missing/generic info.mimetype from downloaded media bytes so
      # stickers/images with `"info": {}` are converted and typed properly
      # (upstream #1169 only falls back to sending animated WebP as a file):
      # - https://github.com/mautrix/telegram/pull/1167
      # - https://github.com/mautrix/telegram/pull/1169
      # - https://github.com/mautrix/telegram/issues/1266
      mautrix-telegram = prev.linyinfeng.mautrix-telegram.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [
          ../patches/mautrix-telegram-animated-webp.patch
        ];
      });
      # TODO drop once upstream scttfrdmn/oidc-pam sets Proxy: http.ProxyFromEnvironment
      # on the device flow HTTP transport in pkg/auth/device_flow.go
      oidc-pam = prev.linyinfeng.oidc-pam.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [
          ../patches/oidc-pam-respect-http-proxy-env.patch
        ];
      });
    };
    # TODO drop once nixpkgs updates hydra past 0-unstable-2026-12-03 (includes
    # NixOS/hydra#2118 / 747cfe9d adding require_nbf for OIDC providers like
    # Zitadel that omit the nbf claim)
    hydra = prev.hydra.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [
        ../patches/hydra-optional-nbf.patch
      ];
    });
    # TODO drop once castxml supports LLVM 23 (ASTContext::getRawCommentNoCache)
    castxml = prev.castxml.override {
      llvmPackages = final.llvmPackages_22;
    };
    matrix-synapse-plugins = prev.matrix-synapse-plugins // {
      # TODO drop once nixpkgs fixes matrix-synapse-s3-storage-provider pname
      # to match its synapse-s3-storage-provider wheel metadata
      matrix-synapse-s3-storage-provider =
        prev.matrix-synapse-plugins.matrix-synapse-s3-storage-provider.overrideAttrs
          {
            dontCheckPythonMetadata = true;
          };
    };
    # TODO drop once nixpkgs mission-center updates DEST_NVTOP_DIR for cargo 1.100's
    # build/<pkg>/<hash>/out layout
    mission-center = prev.mission-center.overrideAttrs (old: {
      postPatch = (old.postPatch or "") + ''
        mkdir -p "$NIX_BUILD_TOP/source/build/subprojects/magpie/src/debug/build/magpie-platform-linux"
        ln -s ../native "$NIX_BUILD_TOP/source/build/subprojects/magpie/src/debug/build/magpie-platform-linux/native"
      '';
    });
    # TODO drop once nixpkgs qq adds nettle_3 to buildInputs or upstream QQ links against nettle 4
    qq = prev.qq.overrideAttrs (old: {
      buildInputs =
        (old.buildInputs or [ ]) ++ lib.optionals prev.stdenv.hostPlatform.isLinux [ final.nettle_3 ];
    });
    pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
      (_pyFinal: pyPrev: {
        # TODO drop once fastmcp updates test_storage_data_structure snapshot for
        # mcp_1's OAuthClientInformationFull.issuer field
        fastmcp = pyPrev.fastmcp.overrideAttrs (old: {
          disabledTests = (old.disabledTests or [ ]) ++ [
            "test_storage_data_structure"
          ];
        });
      })
    ];
  })
]
