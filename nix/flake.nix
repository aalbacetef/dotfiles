{
  description = "declarative package setup";

  inputs = {
    nixpkgs.url = github:NixOS/nixpkgs/nixpkgs-unstable;
    # roc.url = github:roc-lang/roc;
    nixgl.url = github:guibou/nixGL;
    dms = {
      url = "github:AvengeMedia/DankMaterialShell/stable";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    quickshell = {
      url = "git+https://git.outfoxxed.me/quickshell/quickshell";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    rust-overlay.url = "github:oxalica/rust-overlay";

    pinnedRacketVersion.url = github:NixOS/nixpkgs/05bbf675397d5366259409139039af8077d695ce;
    pinnedSolanaVersion.url = github:NixOS/nixpkgs/84b8c066959156b1a1c408d73669592b3ab10a9c;
    pinnedBWVersion.url = github:NixOS/nixpkgs/0bd7f95e4588643f2c2d403b38d8a2fe44b0fc73;
    pinnedDXVersion.url = github:NixOS/nixpkgs/93e8cdce7afc64297cfec447c311470788131cd9;
    pinnedLutrisVersion.url = github:NixOS/nixpkgs/ebc08544afa77957cc348ba72dc490ec73b87f68;
    ## minio-client was dropped from unstable (abandoned upstream), pin the
    ## last revision that still had it.
    pinnedMinioVersion.url = github:NixOS/nixpkgs/3d4b61b07786480f01be030632f9935ece068d8b;
    ## popcorntime was dropped from unstable (upstream project was taken over
    ## and rebuilt; not repackaged), pin the last revision that still had it.
    pinnedPopcorntimeVersion.url = github:NixOS/nixpkgs/42c32c95bf7aba84e28626448999fabe0dd18b44;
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
    pinnedPopcorntimeVersion,
    rust-overlay,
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

      pinnedPopcorntime = final: prev: {
        ## dropped from unstable upstream; clearing knownVulnerabilities since
        ## the pin is a conscious choice to keep it (vendored EOL Electron).
        popcorntime =
          pinnedPopcorntimeVersion.legacyPackages.${prev.system}.popcorntime.overrideAttrs (old: {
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
          ytDlpBun
          pinnedPopcorntime
        ];

        "x86_64-darwin" = [
          pinnedRacket
          pinnedSolana
          pinnedBW
        ];

        ## work mac 
        "aarch64-darwin" = [
          pinnedRacket
          pinnedSolana
          pinnedDX
          noopOverlayARMDarwin
        ];
      };

      pkgsFor = system: import nixpkgs {
        inherit system;
        overlays = (overlay_settings."${system}" or [ ]) ++ [
          securePnpmShadow
          pinnedMinio
          rust-overlay.overlays.default
          ytDlpBun
        ];
      };

      pkgsLinux = pkgsFor "x86_64-linux";
      pkgsDarwinX86 = pkgsFor "x86_64-darwin";
      pkgsDarwinArm = pkgsFor "aarch64-darwin";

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
