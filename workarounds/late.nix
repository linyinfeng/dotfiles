# Workarounds layered on top of ../flake/nixpkgs.nix, only for packages whose
# upstream fix has not reached nixos-unstable yet.
{ channelsOf, lib }:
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
    # Keep skim on the unpatched zellij so it hits cache.nixos.org (skim only
    # uses zellij in nativeCheckInputs).
    # TODO drop together with the zellij-unwrapped patch above
    skim = prev.skim.override {
      zellij = prev.zellij.override {
        inherit (prev) zellij-unwrapped;
      };
    };
    linyinfeng = prev.linyinfeng // {
      # TODO drop once upstream mautrix-telegram converts animated WebP images and
      # stickers to Telegram-playable animations/webm instead of raw file uploads
      # and sniffs application/octet-stream (0.2612.0 already sniffs empty
      # info.MimeType and falls back to file upload for non-sticker animated WebP):
      # - https://github.com/mautrix/telegram/pull/1167
      # - https://github.com/mautrix/telegram/pull/1169
      # - https://github.com/mautrix/telegram/issues/1266
      mautrix-telegram = prev.linyinfeng.mautrix-telegram.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [
          ../patches/mautrix-telegram-animated-webp.patch
        ];
      });
      # TODO drop once mstickereditor updates bindgen >= 0.72 (or nur-packages
      # pins clang_21) to handle LLVM >= 22's removal of CXType_Elaborated:
      # - https://github.com/NixOS/nixpkgs/issues/607211
      # - https://github.com/NixOS/nixpkgs/issues/607215
      mstickereditor = prev.linyinfeng.mstickereditor.override {
        clang = final.llvmPackages_21.clang;
        rustPlatform = final.rustPlatform // {
          bindgenHook = final.rustPlatform.bindgenHook.override {
            clang = final.llvmPackages_21.clang;
          };
        };
      };
      # TODO drop once upstream scttfrdmn/oidc-pam sets Proxy: http.ProxyFromEnvironment
      # on the device flow HTTP transport in pkg/auth/device_flow.go
      oidc-pam = prev.linyinfeng.oidc-pam.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [
          ../patches/oidc-pam-respect-http-proxy-env.patch
        ];
      });
    };
    llm-agents = prev.llm-agents // {
      # TODO drop once numtide/llm-agents.nix relaxes httptools >= 0.9 and fixes
      # pythonMetadataCheckPhase on hermes-agent-unwrapped (wheel name hermes_agent)
      hermes-agent = prev.llm-agents.hermes-agent.override {
        hermes-agent-unwrapped = prev.llm-agents.hermes-agent.unwrapped.overridePythonAttrs (old: {
          dontCheckPythonMetadata = true;
          pythonRelaxDeps = (old.pythonRelaxDeps or [ ]) ++ [ "httptools" ];
        });
      };
    };
    # TODO drop once castxml supports LLVM 23 (ASTContext::getRawCommentNoCache)
    # https://github.com/NixOS/nixpkgs/pull/566321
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
    # build/<pkg>/<hash>/out layout (merged on master:
    # https://github.com/NixOS/nixpkgs/pull/607267)
    mission-center = prev.mission-center.overrideAttrs (old: {
      postPatch = (old.postPatch or "") + ''
        mkdir -p "$NIX_BUILD_TOP/source/build/subprojects/magpie/src/debug/build/magpie-platform-linux"
        ln -s ../native "$NIX_BUILD_TOP/source/build/subprojects/magpie/src/debug/build/magpie-platform-linux/native"
      '';
    });
    # TODO drop once nixpkgs qq adds nettle_3 to buildInputs or upstream QQ links
    # against nettle 4 (merged on master:
    # https://github.com/NixOS/nixpkgs/pull/607145)
    qq = prev.qq.overrideAttrs (old: {
      buildInputs =
        (old.buildInputs or [ ]) ++ lib.optionals prev.stdenv.hostPlatform.isLinux [ final.nettle_3 ];
    });
    # TODO drop once gnustep-base Clang 23 fix reaches nixos-unstable
    # (merged on master: https://github.com/NixOS/nixpkgs/pull/607236)
    gnustep-base = prev.gnustep-base.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [
        (final.fetchpatch {
          url = "https://github.com/gnustep/libs-base/commit/bace6f54fd5fb882cb3adc79c87cc82d5c6d9c70.patch";
          hash = "sha256-+dYOpMulyB2A4O2yILrE0EhrerEmhmN1jY4xwgdxcYo=";
        })
        (final.fetchpatch {
          url = "https://github.com/gnustep/libs-base/commit/4a61eee44f537e5f83f68d447c29a6e5b6e40fdc.patch";
          hash = "sha256-f3v4JxHnUnIoyfecXx4B051OKyWXLLpHrUZbP9N4WYI=";
        })
      ];
    });
    # TODO drop once nixpkgs fixes nix-du integration tests for cargo 1.100's
    # build/<pkg>/<hash>/out layout (cli_test_dir::TestDir::cmd cannot locate binary):
    # https://github.com/NixOS/nixpkgs/issues/607475
    nix-du = prev.nix-du.overrideAttrs (old: {
      postPatch = (old.postPatch or "") + ''
        substituteInPlace tests/common.rs \
          --replace-fail 't.cmd()' 'Command::new(env!("CARGO_BIN_EXE_nix-du"))'
      '';
    });
    pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
      (pyFinal: pyPrev: {
        # TODO drop once fastmcp tests pass against nixpkgs's mcp_1 and xdist
        # (test_storage_data_structure snapshot mismatch + flaky test_stateless_proxy):
        # - https://github.com/NixOS/nixpkgs/issues/607352
        # - https://github.com/NixOS/nixpkgs/pull/563493
        fastmcp = pyPrev.fastmcp.overridePythonAttrs {
          doCheck = false;
        };
        # TODO drop once hid-parser pins flit-core_3 or supports flit-core 4:
        # - https://github.com/NixOS/nixpkgs/issues/607147
        # - https://github.com/NixOS/nixpkgs/pull/607160
        hid-parser = pyPrev.hid-parser.override {
          flit-core = pyFinal.flit-core_3;
        };
        # TODO drop once modal allows setuptools >= 84 in py/pyproject.toml
        modal = pyPrev.modal.overridePythonAttrs (old: {
          postPatch = (old.postPatch or "") + ''
            substituteInPlace pyproject.toml \
              --replace-fail '"setuptools>=83,<84"' '"setuptools>=83"'
          '';
        });
      })
    ];
  })
  (
    final: prev:
    lib.optionalAttrs prev.stdenv.hostPlatform.isStatic {
      # TODO drop once pkgsStatic.gnutls builds on nixos-unstable without failing
      # disallowedReferences on leancrypto (upstream hydra build 358540056 output rejected)
      qemu-user = (channelsOf final).stable.pkgsStatic.qemu-user;
    }
  )
]
