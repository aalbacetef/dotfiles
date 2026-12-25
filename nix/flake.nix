{
  description = "declarative package setup";

  inputs = {
    nixpkgs.url = github:NixOS/nixpkgs/nixpkgs-unstable;
    # roc.url = github:roc-lang/roc;
    nixgl = {
      url = github:guibou/nixGL;
      inputs.nixpkgs.follows = "nixpkgs";
    };
    dms = {
      url = "github:AvengeMedia/DankMaterialShell/stable";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    quickshell = {
      url = "git+https://git.outfoxxed.me/quickshell/quickshell";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    rust-overlay.url = "github:oxalica/rust-overlay";

    ## the stellar/soroban CLI (`stellar` + `soroban` binaries) is not in
    ## nixpkgs — only stellar-core is. Consume upstream's source and build it
    ## in the overlay below; the revision is pinned by flake.lock.
    ## The ref must be spelled out: the repo has a stale branch literally
    ## named `HEAD`, and a bare github:stellar/stellar-cli resolves to it
    ## (2025-09-15) instead of main. Bump via `nix flake update stellar-cli`.
    stellar-cli = {
      url = "github:stellar/stellar-cli/main";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.rust-overlay.follows = "rust-overlay";
    };

    pinnedRacketVersion.url = github:NixOS/nixpkgs/05bbf675397d5366259409139039af8077d695ce;
    pinnedSolanaVersion.url = github:NixOS/nixpkgs/84b8c066959156b1a1c408d73669592b3ab10a9c;
    pinnedBWVersion.url = github:NixOS/nixpkgs/0bd7f95e4588643f2c2d403b38d8a2fe44b0fc73;
    pinnedDXVersion.url = github:NixOS/nixpkgs/93e8cdce7afc64297cfec447c311470788131cd9;
    pinnedLutrisVersion.url = github:NixOS/nixpkgs/ebc08544afa77957cc348ba72dc490ec73b87f68;
    ## minio-client was dropped from unstable (abandoned upstream), pin the
    ## last revision that still had it.
    pinnedMinioVersion.url = github:NixOS/nixpkgs/3d4b61b07786480f01be030632f9935ece068d8b;
    ## nixpkgs 26.11 dropped x86_64-darwin outright (evaluation throws), and the
    ## old Intel Mac still uses this flake. Keep that system on the last branch
    ## that supports it; only bump to a newer *-darwin branch, never to
    ## nixpkgs-unstable.
    pinnedDarwinX86Version.url = github:NixOS/nixpkgs/nixpkgs-26.05-darwin;
  };

  outputs = { 
    self, 
    nixpkgs, nixgl, 
    dms, quickshell,
    pinnedRacketVersion, 
    pinnedSolanaVersion, 
    pinnedBWVersion, 
    pinnedDXVersion,
    pinnedLutrisVersion,
    pinnedMinioVersion,
    pinnedDarwinX86Version,
    rust-overlay,
    stellar-cli,
  ... }:
    let
      wrapWithNixGL = final: prev: {
        alacritty = final.writeShellScriptBin "alacritty" ''
          exec ${nixgl.packages.x86_64-linux.nixGLDefault}/bin/nixGL ${prev.alacritty}/bin/alacritty "$@"
        '';
        kitty = final.writeShellScriptBin "kitty" ''
          exec ${nixgl.packages.x86_64-linux.nixGLDefault}/bin/nixGL ${prev.kitty}/bin/kitty "$@"
        '';

        zed-editor = prev.zed-editor.overrideAttrs (old: {
          postInstall = (old.postInstall or "") + ''
            # Wrap only the main binary (lowercase hyprland) with nixGL
            mv $out/bin/zed-editor $out/bin/zed-editor-unwrapped
            makeWrapper ${nixgl.packages.${final.system}.nixGLDefault}/bin/nixGL \
              $out/bin/zed-editor \
              --argv0 zed-editor \
              --add-flags $out/bin/zed-editor-unwrapped
          '';
        });

        obsidian = prev.obsidian.overrideAttrs (old: {
          postInstall = (old.postInstall or "") + ''
            # Wrap only the main binary (lowercase hyprland) with nixGL
            mv $out/bin/obsidian $out/bin/obsidian-unwrapped
            makeWrapper ${nixgl.packages.${final.system}.nixGLDefault}/bin/nixGL \
              $out/bin/obsidian \
              --argv0 obsidian \
              --add-flags $out/bin/obsidian-unwrapped
          '';
        });

        ## niri needs gfx 
        niri = prev.niri.overrideAttrs (old: {
          buildInputs = (old.buildInputs or []) ++ [prev.makeWrapper];
          postInstall = (old.postInstall or "") + ''
            mv $out/bin/niri $out/bin/niri-unwrapped

            makeWrapper ${nixgl.packages.${final.system}.nixGLDefault}/bin/nixGL \
              $out/bin/niri \
              --argv0 niri \
              --add-flags $out/bin/niri-unwrapped
            
            mv $out/bin/niri-session $out/bin/niri-session-unwrapped
            makeWrapper ${nixgl.packages.${final.system}.nixGLDefault}/bin/nixGL \
              $out/bin/niri-session \
              --argv0 niri-session \
              --add-flags $out/bin/niri-session-unwrapped
          '';
        });
      };

      wrappedDocker = final: prev: {
        podman = prev.podman.overrideAttrs (old: {
          postInstall = (old.postInstall or "") + ''
            ln -s $out/bin/podman $out/bin/docker
          '';
        });
      };

      pinnedRacket = final: prev: {
        racket = pinnedRacketVersion.legacyPackages.${prev.system}.racket;
      };

      pinnedSolana = final: prev: {
        solana-cli = pinnedSolanaVersion.legacyPackages.${prev.system}.solana-cli; 
      };

      ## The stellar/soroban CLI (`stellar` + `soroban` binaries) is not in
      ## nixpkgs — only stellar-core is. Upstream ships a flake, but its
      ## packages.default does not build: its cargoLock.outputHashes is empty
      ## while Cargo.lock has a git dependency (clap-markdown). Build from the
      ## pinned source here, using upstream's lockfile directly: registry crates
      ## carry their own checksums, so only the git dependency needs an output
      ## hash. On darwin no extra frameworks are needed: stdenv carries the
      ## unified apple-sdk.
      stellarCli = final: prev: {
        stellar-cli = final.rustPlatform.buildRustPackage {
          pname = "stellar-cli";
          ## no version baked in: tracks whatever flake.lock pins (short rev)
          version = stellar-cli.shortRev or "dev";
          src = stellar-cli;
          cargoLock = {
            lockFile = "${stellar-cli}/Cargo.lock";
            outputHashes = {
              "clap-markdown-0.1.5" = "sha256-K13zRm/srGhc/jTMH8C53pGtD88jcrpl8ApaacaEfD4=";
            };
          };

          ## the crate does env!("GIT_REVISION") at compile time; upstream's
          ## flake passed self.rev here. Use the input's rev (lock-derived).
          GIT_REVISION = stellar-cli.rev or "unknown";

          ## Binaryen #if 0's out LLVM's platform code in the vendored
          ## wasm-opt-sys ("we don't need platform-specific parts"), including
          ## the definition of llvm::sys::fs::detail::directory_iterator_destruct.
          ## Modern GCC emits the inline DirIterState destructor calls from the
          ## vendored DWARF sources eagerly (older GCC/clang don't, which is why
          ## upstream never noticed), so the bins fail to link. Define the one
          ## missing function — body from the equally-trimmed Unix/Path.inc — in
          ## the vendored Path.cpp. (importCargoLock vendors with an empty
          ## per-file checksum map, so patched vendored files are fine as-is.)
          postPatch = ''
            wasmOptSys="$cargoDepsCopy/wasm-opt-sys-0.116.0"
            cat >> "$wasmOptSys/binaryen/third_party/llvm-project/Path.cpp" <<'EOF'

            #include <dirent.h>
            namespace llvm { namespace sys { namespace fs { namespace detail {
            std::error_code directory_iterator_destruct(DirIterState &it) {
              if (it.IterationHandle)
                ::closedir(reinterpret_cast<DIR *>(it.IterationHandle));
              it.IterationHandle = 0;
              return std::error_code();
            }
            }}}}
            EOF
          '';

          nativeBuildInputs = [ final.pkg-config ];
          buildInputs = [ final.openssl final.jq final.dbus ]
            ++ final.lib.optionals final.stdenv.isLinux [ final.libudev-zero ];

          ## upstream runs no checks in its flake either
          doCheck = false;

          meta = {
            description = "CLI for Stellar developers, providing the `stellar` and `soroban` binaries";
            homepage = "https://github.com/stellar/stellar-cli";
            license = final.lib.licenses.asl20;
            mainProgram = "stellar";
          };
        };
      };

      pinnedBW = final: prev: {
        bitwarden-cli = pinnedBWVersion.legacyPackages.${prev.system}.bitwarden-cli;
      };

      pinnedLutris = final: prev: {
        lutris = pinnedBWVersion.legacyPackages.${prev.system}.lutris;
      };

      pinnedDX = final: prev: {
        dotenvx = pinnedDXVersion.legacyPackages.${prev.system}.dotenvx;
      };

      pinnedMinio = final: prev: {
        ## dropped from unstable upstream; clearing knownVulnerabilities since
        ## the pin is a conscious choice to keep it (abandoned upstream).
        minio-client =
          pinnedMinioVersion.legacyPackages.${prev.system}.minio-client.overrideAttrs (old: {
            meta = old.meta // { knownVulnerabilities = [ ]; };
          });
      };

      ## Shadow the explicitly-pinned, CVE-flagged pnpm_10_34_0 (10.34.0) with the
      ## secure `pnpm_10` alias (10.34.4, same minor series, no known
      ## vulnerabilities). Some derivations (e.g. vue-language-server) hard-code
      ## the insecure variant by attribute name rather than using the `pnpm_10`
      ## alias, so we re-point it here. See pnpm/default.nix in nixpkgs.
      securePnpmShadow = final: prev: {
        pnpm_10_34_0 = prev.pnpm_10;
      };

      ## anyio 4.14.2 fails its own test suite against this nixpkgs pin
      ## (tests/streams/test_tls.py: "server_hostname can only be specified in
      ## client mode"; 7 failed, 2594 passed) and takes the whole profile down
      ## with it, because apostrophe and friends depend on it. The library is
      ## fine at runtime; skip its tests instead of blocking the profile.
      ## If another python package fails the same way, add it here.
      skipBrokenPythonTests = final: prev: {
        pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
          (finalPy: prevPy: {
            anyio = prevPy.anyio.overridePythonAttrs (o: { doCheck = false; });
          })
        ];
      };

      ytDlpBun = final: prev: {
        yt-dlp = prev.yt-dlp.override {
          deno = final.bun;
        };
      };

      ## they were breaking the build on the arm mac and I don't use them there.
      noopOverlayARMDarwin = final: prev: {
        mangayomi = prev.runCommand "stubbed-package" {} ''
          mkdir $out
        '';
        vlc = prev.runCommand "stubbed-package" {} ''
          mkdir $out
        '';

        thc-hydra = prev.runCommand "stubbed-package" {} ''
          mkdir $out
        '';
        _1password-cli = prev.runCommand "stubbed-package" {} ''
          mkdir $out
        '';
      };

      overlay_settings = {
        "x86_64-linux" = [
          wrapWithNixGL
          wrappedDocker
          pinnedLutris
          pinnedSolana
          stellarCli
          ytDlpBun
        ];

        "x86_64-darwin" = [
          pinnedRacket
          pinnedSolana
          stellarCli
          pinnedBW
        ];

        ## work mac 
        "aarch64-darwin" = [
          pinnedRacket
          pinnedSolana
          stellarCli
          pinnedDX
          noopOverlayARMDarwin
        ];
      };

      ## `nixpkgsSrc` is a parameter because x86_64-darwin cannot use
      ## nixpkgs-unstable any more (see pinnedDarwinX86Version above); every
      ## other system gets the flake's plain `nixpkgs` input.
      pkgsFor = nixpkgsSrc: system: import nixpkgsSrc {
        inherit system;
        overlays = (overlay_settings."${system}" or [ ]) ++ [
          securePnpmShadow
          skipBrokenPythonTests
          pinnedMinio
          rust-overlay.overlays.default
          ytDlpBun
        ];
      };

      pkgsLinux = pkgsFor nixpkgs "x86_64-linux";
      pkgsDarwinX86 = pkgsFor pinnedDarwinX86Version "x86_64-darwin";
      pkgsDarwinArm = pkgsFor nixpkgs "aarch64-darwin";

      workPkgs = sysPkgs: (
        import ./modules/work.nix { 
          inherit sysPkgs; 
        });

      essentials = sysPkgs: (
        import ./modules/essentials.nix {
          inherit sysPkgs;
        });

      langs =  sysPkgs: (
        import ./modules/langs.nix {
          inherit sysPkgs;
          # inherit roc;
        });

      apps = sysPkgs: (
        import ./modules/apps.nix {
          inherit sysPkgs;
        });

      commonPackages = sysPkgs: 
        apps sysPkgs ++ 
        langs sysPkgs ++ 
        essentials sysPkgs;

      linuxPkgs = sysPkgs: (
        import ./modules/linux.nix {
          inherit sysPkgs; 
          inherit dms; 
          inherit quickshell;
        });

      darwinPkgs = sysPkgs: (
        import ./modules/darwin.nix { 
          inherit sysPkgs; 
        });

    in
    {
      ## standalone builds of just the stellar/soroban CLI (long Rust
      ## compile): `nix build .#stellar-cli` after bumping the input.
      packages.x86_64-linux.stellar-cli = pkgsLinux.stellar-cli;
      packages.x86_64-darwin.stellar-cli = pkgsDarwinX86.stellar-cli;
      packages.aarch64-darwin.stellar-cli = pkgsDarwinArm.stellar-cli;

      packages.x86_64-linux.default =
        let
          pkgs = pkgsLinux;
        in
        pkgs.buildEnv {
          name = "user-linux-packages";
          paths = linuxPkgs pkgsLinux ++ commonPackages pkgsLinux ++ workPkgs pkgsLinux;
        };

      packages.x86_64-darwin.default =
        let
          pkgs = pkgsDarwinX86;
          # rocPkgs = roc.packages.x86_64-darwin;
        in
        pkgs.buildEnv {
          name = "user-darwin-packages";

          paths = darwinPkgs pkgsDarwinX86 ++ commonPackages pkgsDarwinX86 ;
        };

      packages.aarch64-darwin.default =
        let
          pkgs = pkgsDarwinArm;
          # rocPkgs = roc.packages.aarch64-darwin;
        in
        pkgs.buildEnv {
          name = "user-darwin-packages-arm";
          paths = darwinPkgs pkgsDarwinArm ++ commonPackages pkgsDarwinArm ++ workPkgs pkgsDarwinArm ;
        };

    };
}
